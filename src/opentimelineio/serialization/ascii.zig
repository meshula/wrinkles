//! TLA / TLCA codec: the human-readable text encoding of timelines and
//! collections (syntax: see tla_text.zig).
//!
//! Documents are the schema types written by reflection (`tla_text`), with
//! a few general rules (`file_field_name`, `FileType`):
//! - optional fields drop their `maybe_` prefix; null fields and fields at
//!   their default value are omitted
//! - `Ordinate` is a number; intervals and control points are `[a, b]`
//! - enums are tags (`.red`) and unions `.tag(value)`; composition handles
//!   are written as the item they point to (`.clip(.{...})`)
//!
//! and two deliberate conversions, in the file views below:
//! - clip and media bounds are `.discrete([i, j])` (sample indices of the
//!   media's discrete partition) or `.continuous([a, b])`, following
//!   `schema.BoundsWritePolicy` (bounds.zig)
//! - clip and marker metadata is stored once per content hash in the
//!   document's `metadata_map` (written first) and referenced by
//!   `metadata_hash`; or inline (`.inline_metadata`), or not at all
//!   (`.no_metadata`).  Entries of the map that nothing references are the
//!   root timeline's / collection's own metadata.
//!
//! Codec interface (see adapter.zig):
//!   `TimelineCodec.read` / `.write`   - .tla
//!   `CollectionCodec.read` / `.write` - .tlca

const std = @import("std");

const opentime = @import("opentime");
const sampling = @import("sampling");
const curve = @import("curve");

const schema = @import("../schema.zig");
const json_metadata = @import("../json_metadata.zig");

const versioning = @import("versioning.zig");
const format_m = @import("format.zig");
const tla_text = @import("tla_text.zig");
const bounds_m = @import("bounds.zig");
const reflect = @import("reflect.zig");

const log = std.log.scoped(.tla);

const Timeline = schema.Timeline;
const Collection = schema.Collection;
const Clip = schema.Clip;
const MediaReference = schema.MediaReference;
const Marker = schema.Marker;
const Stack = schema.Stack;
const Handle = schema.references.CompositionItemHandle;
const Partitions = @FieldType(Timeline, "discrete_space_partitions");
const Domain = @FieldType(MediaReference, "domain");
const MetadataMode = format_m.WriteOptions.MetadataMode;

/// Placeholder type for values to discard while parsing (e.g. metadata
/// when reading with `.all_except_metadata`).
pub const SkippedValue = tla_text.SkippedValue;

// ----------------------------------------------------------------------------
// File layout: general rules and file views
// ----------------------------------------------------------------------------

/// Name of schema field `name` in TLA: optional fields drop their `maybe_`
/// prefix.
fn file_field_name(
    comptime name: []const u8,
) []const u8
{
    const prefix = "maybe_";
    return (
        if (comptime std.mem.startsWith(u8, name, prefix)) name[prefix.len..]
        else name
    );
}

/// The type `T` is written as.  `Meta` is the type of inline metadata and
/// `Map` of a nested timeline's own metadata entries (`SkippedValue` to
/// discard them while parsing).
fn FileType(
    comptime T: type,
    comptime Meta: type,
    comptime Map: type,
) type
{
    return switch (T) {
        opentime.Ordinate => f64,
        opentime.ContinuousInterval, curve.ControlPoint => [2]f64,
        MediaReference => MediaReferenceFile,
        Clip => ClipFile(Meta),
        Marker => MarkerFile(Meta),
        Timeline => TimelineFile(Map),
        else => T,
    };
}

/// A clip as written: bounds in file form, metadata by hash (or inline).
fn ClipFile(
    comptime Meta: type,
) type
{
    return struct {
        name: []const u8 = "",
        bounds_s: ?bounds_m.FileBounds = null,
        media: MediaReference,
        /// Key of the clip's metadata in the document's `metadata_map`.
        metadata_hash: ?[]const u8 = null,
        /// The clip's metadata stored inline instead.
        metadata: ?Meta = null,
        markers: []Marker = &.{},
    };
}

/// A media reference as written: bounds in file form.
const MediaReferenceFile = struct {
    data_reference: schema.MediaDataReference,
    bounds_s: ?bounds_m.FileBounds = null,
    domain: Domain,
    discrete_partition: ?sampling.SampleIndexGenerator = null,
    interpolating: schema.ResamplingBehavior = .default_from_domain,
};

/// A marker as written: metadata by hash (or inline).
fn MarkerFile(
    comptime Meta: type,
) type
{
    return struct {
        name: []const u8 = "",
        marked_range: opentime.ContinuousInterval,
        color: schema.MarkerColor = .red,
        comment: []const u8 = "",
        metadata_hash: ?[]const u8 = null,
        metadata: ?Meta = null,
    };
}

/// A timeline nested in a collection; its own metadata entries are stored
/// inline.
fn TimelineFile(
    comptime Map: type,
) type
{
    return struct {
        name: []const u8 = "",
        metadata_map: ?Map = null,
        tracks: Stack = .empty,
        discrete_space_partitions: Partitions = .no_discretizations,
        markers: []Marker = &.{},
    };
}

/// A TLA document: the root timeline, with the document's schema version
/// and metadata map (written first, so readers have it before the clips).
fn TimelineDocument(
    comptime Map: type,
) type
{
    return struct {
        schema_version: u32,
        name: []const u8 = "",
        metadata_map: ?Map = null,
        tracks: Stack = .empty,
        discrete_space_partitions: Partitions = .no_discretizations,
        markers: []Marker = &.{},
    };
}

/// A TLCA document: the root collection, with the document's schema
/// version and metadata map.
fn CollectionDocument(
    comptime Map: type,
) type
{
    return struct {
        schema_version: u32,
        name: []const u8 = "",
        description: []const u8 = "",
        metadata_map: ?Map = null,
        children: []Handle = &.{},
    };
}

/// The type of a document's root `metadata_map` while parsing: handing the
/// parsed map to the `ReadRules` (`from_file`) lets the clips after it
/// resolve their hashes in the same pass.
const RootMap = struct {};

// ----------------------------------------------------------------------------
// Writing
// ----------------------------------------------------------------------------

/// `tla_text` rules for writing (see `FileType`).  Clip and marker
/// metadata is added to `collector`'s map as it is written.
const WriteRules = struct {
    scratch: std.mem.Allocator,
    metadata_mode: MetadataMode,
    collector: MetadataCollector,

    pub fn field_name(
        comptime name: []const u8,
    ) []const u8
    {
        return file_field_name(name);
    }

    pub const omit_defaults = true;

    pub fn File(
        comptime T: type,
    ) type
    {
        return FileType(T, std.json.Value, std.json.ObjectMap);
    }

    pub fn to_file(
        self: *WriteRules,
        comptime T: type,
        value: T,
    ) tla_text.ConversionError!File(T)
    {
        return switch (T) {
            opentime.Ordinate => value.as(f64),
            opentime.ContinuousInterval => .{
                value.start.as(f64),
                value.end.as(f64),
            },
            curve.ControlPoint => .{ value.in.as(f64), value.out.as(f64) },
            MediaReference => .{
                .data_reference = value.data_reference,
                .bounds_s = try bounds_m.to_file(
                    value.maybe_bounds_s,
                    value.maybe_discrete_partition,
                    value.bounds_write_policy,
                ),
                .domain = value.domain,
                .discrete_partition = value.maybe_discrete_partition,
                .interpolating = value.interpolating,
            },
            Clip => clip_blk: {
                var file: File(Clip) = .{
                    .name = value.name,
                    .bounds_s = try bounds_m.to_file(
                        value.maybe_bounds_s,
                        value.media.maybe_discrete_partition,
                        value.bounds_write_policy,
                    ),
                    .media = value.media,
                    .markers = value.markers,
                };
                try self.set_metadata(&file, value.maybe_metadata_json);
                break :clip_blk file;
            },
            Marker => marker_blk: {
                var file: File(Marker) = .{
                    .name = value.name,
                    .marked_range = value.marked_range,
                    .color = value.color,
                    .comment = value.comment,
                };
                try self.set_metadata(&file, value.maybe_metadata_json);
                break :marker_blk file;
            },
            Timeline => .{
                .name = value.name,
                .metadata_map = (
                    if (self.metadata_mode == .no_metadata) null
                    else own_entries(value.metadata_map)
                ),
                .tracks = value.tracks,
                .discrete_space_partitions = value.discrete_space_partitions,
                .markers = value.markers,
            },
            else => unreachable,
        };
    }

    /// Store `maybe_json` on a clip or marker view as the metadata mode
    /// says.
    fn set_metadata(
        self: *WriteRules,
        file: anytype,
        maybe_json: ?std.json.Value,
    ) error{OutOfMemory}!void
    {
        const json = maybe_json orelse return;
        switch (self.metadata_mode) {
            .hash_reference => {
                file.metadata_hash = try self.collector.add(json);
            },
            .inline_metadata => file.metadata = json,
            .no_metadata => {},
        }
    }
};

/// The object of a timeline's / collection's own metadata, or null.
fn own_entries(
    maybe_json: ?std.json.Value,
) ?std.json.ObjectMap
{
    const json = maybe_json orelse return null;
    return switch (json) {
        .object => |obj| if (obj.count() > 0) obj else null,
        else => null,
    };
}

/// Builds a document's metadata map: clip and marker metadata by content
/// hash, plus the root's own entries.
const MetadataCollector = struct {
    scratch: std.mem.Allocator,
    map: std.json.ObjectMap = .empty,

    /// Store `json` under its content hash (once); return the key.
    fn add(
        self: *MetadataCollector,
        json: std.json.Value,
    ) error{OutOfMemory}![]const u8
    {
        const key = json_metadata.hash_key(json);
        const entry = try self.map.getOrPut(self.scratch, &key);
        if (!entry.found_existing)
        {
            entry.key_ptr.* = try self.scratch.dupe(u8, &key);
            entry.value_ptr.* = json;
        }
        return entry.key_ptr.*;
    }

    /// Add the root's own entries under their own keys (an entry with a
    /// key already in the map is already there).
    fn add_own(
        self: *MetadataCollector,
        maybe_json: ?std.json.Value,
    ) error{OutOfMemory}!void
    {
        const obj = own_entries(maybe_json) orelse return;
        var iter = obj.iterator();
        while (iter.next())
            |entry|
        {
            const slot = try self.map.getOrPut(self.scratch, entry.key_ptr.*);
            if (!slot.found_existing)
            {
                slot.value_ptr.* = entry.value_ptr.*;
            }
        }
    }
};

/// Write `doc` (a `*Timeline` or `*Collection` document) as TLA/TLCA with
/// the given metadata mode, downgrading the text if it asks for an older
/// schema version.
fn write_document(
    comptime Content: type,
    allocator: std.mem.Allocator,
    doc: format_m.Document(Content),
    metadata_mode: MetadataMode,
    writer: *std.Io.Writer,
) !void
{
    // the views share the document's values; only their containers and
    // the metadata map are allocated
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const scratch = arena.allocator();

    const current = versioning.CURRENT_SCHEMA_VERSION;
    if (doc.schema_version == current)
    {
        return write_current(
            Content,
            scratch,
            doc.content,
            metadata_mode,
            writer,
        );
    }

    // an older version: write the current text, then downgrade it
    var buffer: std.Io.Writer.Allocating = .init(scratch);
    try write_current(
        Content,
        scratch,
        doc.content,
        metadata_mode,
        &buffer.writer,
    );
    try writer.writeAll(
        try downgrade_text(
            versioning.TextDowngrades,
            current,
            scratch,
            buffer.written(),
            doc.schema_version,
        ),
    );
}

/// Write `content` as a current-version TLA/TLCA document.
///
/// The structure is written first, into a buffer, collecting the metadata
/// map as clips are written; the document then starts with the map, so
/// readers have it before the clips that refer to it.
fn write_current(
    comptime Content: type,
    scratch: std.mem.Allocator,
    content: Content,
    metadata_mode: MetadataMode,
    writer: *std.Io.Writer,
) !void
{
    var rules: WriteRules = .{
        .scratch = scratch,
        .metadata_mode = metadata_mode,
        .collector = .{ .scratch = scratch },
    };

    var body: std.Io.Writer.Allocating = .init(scratch);
    const is_collection = Content == *Collection;
    if (is_collection)
    {
        const fields: struct { children: []Handle = &.{} } = .{
            .children = content.children,
        };
        try tla_text.write_with(&body.writer, fields, &rules);
    }
    else
    {
        const fields: struct {
            tracks: Stack = .empty,
            discrete_space_partitions: Partitions = .no_discretizations,
            markers: []Marker = &.{},
        } = .{
            .tracks = content.tracks,
            .discrete_space_partitions = content.discrete_space_partitions,
            .markers = content.markers,
        };
        try tla_text.write_with(&body.writer, fields, &rules);
    }

    if (metadata_mode != .no_metadata)
    {
        try rules.collector.add_own(
            if (is_collection) content.maybe_metadata_json
            else content.metadata_map,
        );
    }
    const map = rules.collector.map;
    const header: struct {
        schema_version: u32,
        name: []const u8 = "",
        description: []const u8 = "",
        metadata_map: ?std.json.ObjectMap = null,
    } = .{
        .schema_version = versioning.CURRENT_SCHEMA_VERSION,
        .name = content.name,
        .description = if (is_collection) content.description else "",
        .metadata_map = if (map.count() > 0) map else null,
    };
    try tla_text.write_with(writer, header, &rules);
    try writer.writeAll(body.written());
}

// ----------------------------------------------------------------------------
// Reading
// ----------------------------------------------------------------------------

/// `tla_text` rules for reading (see `FileType`).  With `skip`, metadata
/// is consumed without being built.
fn ReadRules(
    comptime skip: bool,
) type
{
    const Meta = if (skip) SkippedValue else std.json.Value;
    const Map = if (skip) SkippedValue else std.json.ObjectMap;

    return struct {
        scratch: std.mem.Allocator,
        /// The document's metadata map, once it has been read.
        maybe_map: ?std.json.ObjectMap = null,
        map_seen: bool = false,
        /// Keys of the map that clips and markers refer to.
        referenced: std.StringHashMapUnmanaged(void) = .empty,

        const Self = @This();

        pub fn field_name(
            comptime name: []const u8,
        ) []const u8
        {
            return file_field_name(name);
        }

        pub const omit_defaults = true;

        pub fn File(
            comptime T: type,
        ) type
        {
            if (T == RootMap)
            {
                return Map;
            }
            return FileType(T, Meta, Map);
        }

        pub fn from_file(
            self: *Self,
            comptime T: type,
            file: File(T),
        ) tla_text.ConversionError!T
        {
            return switch (T) {
                RootMap => root_blk: {
                    if (!skip)
                    {
                        if (!self.map_seen)
                        {
                            self.maybe_map = file;
                        }
                    }
                    self.map_seen = true;
                    break :root_blk .{};
                },
                opentime.Ordinate => .init(file),
                opentime.ContinuousInterval => .{
                    .start = .init(file[0]),
                    .end = .init(file[1]),
                },
                curve.ControlPoint => .{
                    .in = .init(file[0]),
                    .out = .init(file[1]),
                },
                MediaReference => .{
                    .data_reference = file.data_reference,
                    .maybe_bounds_s = try bounds_m.from_file(
                        file.bounds_s,
                        file.discrete_partition,
                    ),
                    .bounds_write_policy = bounds_m.policy_of(file.bounds_s),
                    .domain = file.domain,
                    .maybe_discrete_partition = file.discrete_partition,
                    .interpolating = file.interpolating,
                },
                Clip => .{
                    .name = file.name,
                    .maybe_bounds_s = try bounds_m.from_file(
                        file.bounds_s,
                        file.media.maybe_discrete_partition,
                    ),
                    .bounds_write_policy = bounds_m.policy_of(file.bounds_s),
                    .media = file.media,
                    .maybe_metadata_json = try self.metadata(
                        file.metadata_hash,
                        file.metadata,
                    ),
                    .markers = file.markers,
                },
                Marker => .{
                    .name = file.name,
                    .marked_range = file.marked_range,
                    .color = file.color,
                    .comment = file.comment,
                    .maybe_metadata_json = try self.metadata(
                        file.metadata_hash,
                        file.metadata,
                    ),
                },
                Timeline => .{
                    .name = file.name,
                    .tracks = file.tracks,
                    .discrete_space_partitions = file.discrete_space_partitions,
                    .markers = file.markers,
                    .metadata_map = (
                        if (skip) null
                        else if (file.metadata_map)
                            |obj|
                            std.json.Value{ .object = obj }
                        else
                            null
                    ),
                },
                else => unreachable,
            };
        }

        /// The metadata of a clip or marker: inline, or its hash's entry in
        /// the document's map.
        fn metadata(
            self: *Self,
            maybe_hash: ?[]const u8,
            maybe_inline: ?Meta,
        ) tla_text.ConversionError!?std.json.Value
        {
            if (maybe_hash != null and maybe_inline != null)
            {
                return error.ConflictingClipMetadata;
            }
            if (skip)
            {
                return null;
            }
            else
            {
                if (maybe_inline)
                    |value|
                {
                    return value;
                }
                const hash = maybe_hash orelse return null;
                const map = (
                    self.maybe_map
                    orelse return error.UnknownMetadataHash
                );
                const entry = map.getEntry(hash) orelse {
                    return error.UnknownMetadataHash;
                };
                try self.referenced.put(self.scratch, entry.key_ptr.*, {});
                return entry.value_ptr.*;
            }
        }

        /// The map's entries that no clip or marker refers to (the root's
        /// own metadata), or null.
        fn unreferenced(
            self: *const Self,
        ) error{OutOfMemory}!?std.json.Value
        {
            const map = self.maybe_map orelse return null;
            var result: std.json.ObjectMap = .empty;
            var iter = map.iterator();
            while (iter.next())
                |entry|
            {
                if (!self.referenced.contains(entry.key_ptr.*))
                {
                    try result.put(
                        self.scratch,
                        entry.key_ptr.*,
                        entry.value_ptr.*,
                    );
                }
            }
            if (result.count() == 0)
            {
                return null;
            }
            return .{ .object = result };
        }
    };
}

/// Parse TLA/TLCA text as `Content` (`*Timeline` or `*Collection`) into
/// `scratch`.  The result points into `source` and `scratch`.
fn parse_content(
    comptime Content: type,
    comptime skip: bool,
    scratch: std.mem.Allocator,
    source: [:0]const u8,
) !Content
{
    const is_collection = Content == *Collection;
    const Document = (
        if (is_collection) CollectionDocument(RootMap)
        else TimelineDocument(RootMap)
    );

    var rules: ReadRules(skip) = .{ .scratch = scratch };
    var diagnostics: tla_text.Diagnostics = .{};
    const document = tla_text.parse_with(
        Document,
        scratch,
        source,
        &diagnostics,
        &rules,
    )
    catch |err| retry: {
        // a map written after the clips that use it: read it first
        if (skip or err != error.UnknownMetadataHash or rules.map_seen)
        {
            log.warn(
                "{t} at line {d}, column {d}",
                .{ err, diagnostics.line, diagnostics.column },
            );
            return err;
        }
        const span = (
            try tla_text.root_field_span(scratch, source, "metadata_map")
            orelse return err
        );
        rules = .{
            .scratch = scratch,
            .maybe_map = try tla_text.parse_span(
                std.json.ObjectMap,
                scratch,
                source,
                span,
            ),
            .map_seen = true,
        };
        break :retry try tla_text.parse_with(
            Document,
            scratch,
            source,
            &diagnostics,
            &rules,
        );
    };

    const own = try rules.unreferenced();
    const result = try scratch.create(@typeInfo(Content).pointer.child);
    result.* = (
        if (is_collection) .{
            .name = document.name,
            .description = document.description,
            .children = document.children,
            .maybe_metadata_json = own,
        }
        else .{
            .name = document.name,
            .tracks = document.tracks,
            .discrete_space_partitions = document.discrete_space_partitions,
            .markers = document.markers,
            .metadata_map = own,
        }
    );
    return result;
}

/// Read a TLA/TLCA document from `reader`.  The result owns all of its
/// memory: parsing happens in a scratch arena (so a rejected document
/// leaks nothing) and the result is deep-copied into `allocator`.
///
/// Older documents are upgraded with `versioning.TextUpgrades` before they
/// are parsed, so the result is always at the current schema version.
fn read_document(
    comptime Content: type,
    allocator: std.mem.Allocator,
    reader: *std.Io.Reader,
    options: format_m.ReadOptions,
) !format_m.Document(Content)
{
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const scratch = arena.allocator();

    const source = try reader.allocRemainingAlignedSentinel(
        scratch,
        .unlimited,
        .@"1",
        0,
    );
    const current_source = try upgrade_text(
        versioning.TextUpgrades,
        versioning.CURRENT_SCHEMA_VERSION,
        scratch,
        source,
        if (Content == *Collection) versioning.OLDEST_COLLECTION_VERSION
        else versioning.OLDEST_TIMELINE_VERSION,
    );

    const content = switch (options.content_filter) {
        .all => try parse_content(Content, false, scratch, current_source),
        .all_except_metadata => try parse_content(
            Content,
            true,
            scratch,
            current_source,
        ),
    };
    return .{
        .schema_version = versioning.CURRENT_SCHEMA_VERSION,
        .content = try reflect.deep_clone(Content, allocator, content),
    };
}

// ----------------------------------------------------------------------------
// Schema versions: text steps (see versioning.zig)
// ----------------------------------------------------------------------------

/// The root `.schema_version` of TLA/TLCA text.
fn text_schema_version(
    scratch: std.mem.Allocator,
    source: [:0]const u8,
) !u32
{
    const span = (
        try tla_text.root_field_span(scratch, source, "schema_version")
        orelse return error.MissingField
    );
    return std.fmt.parseInt(u32, span, 0) catch error.InvalidNumber;
}

/// `source` with its root `.schema_version` set to `version`.
fn with_schema_version(
    scratch: std.mem.Allocator,
    source: []const u8,
    version: u32,
) ![:0]const u8
{
    const terminated = try scratch.dupeSentinel(u8, source, 0);
    const span = (
        try tla_text.root_field_span(scratch, terminated, "schema_version")
        orelse return error.MissingField
    );
    const start = @intFromPtr(span.ptr) - @intFromPtr(terminated.ptr);
    return try std.fmt.allocPrintSentinel(
        scratch,
        "{s}{d}{s}",
        .{ source[0..start], version, source[start + span.len ..] },
        0,
    );
}

/// Bring TLA/TLCA `source` up to `current` with the text steps in
/// `Upgrades`.  Text already at `current` is returned as is.
///
/// `noinline`: this is a cold path, and inlining it into `parse_tla`
/// measurably slows the parse that follows (about 7% on large files read
/// without metadata).
noinline fn upgrade_text(
    comptime Upgrades: type,
    comptime current: u32,
    scratch: std.mem.Allocator,
    source: [:0]const u8,
    oldest: u32,
) ![:0]const u8
{
    const version = try text_schema_version(scratch, source);
    if (version == current)
    {
        return source;
    }
    if (version > current)
    {
        return error.SchemaVersionNewerThanSupported;
    }
    if (version < oldest)
    {
        return error.UpgradeNotSupported;
    }

    var doc: versioning.TextDocument = .{
        .schema_version = version,
        .bytes = source,
    };
    try versioning.upgrade_with(Upgrades, scratch, &doc, current);
    return try with_schema_version(scratch, doc.bytes, current);
}

/// Bring current-version TLA/TLCA `text` down to `target` with the text
/// steps in `Downgrades`.
fn downgrade_text(
    comptime Downgrades: type,
    comptime current: u32,
    scratch: std.mem.Allocator,
    text: []const u8,
    target: u32,
) ![]const u8
{
    var doc: versioning.TextDocument = .{
        .schema_version = current,
        .bytes = text,
    };
    try versioning.downgrade_with(Downgrades, scratch, &doc, target);
    return try with_schema_version(scratch, doc.bytes, target);
}


// ----------------------------------------------------------------------------
// Codec interface (see adapter.zig)
// ----------------------------------------------------------------------------

/// TLA: timeline document in TLA text.
pub const TimelineCodec = struct {
    /// Older versions are written by downgrading the current text.
    pub const Downgrades = versioning.TextDowngrades;

    pub fn read(
        allocator: std.mem.Allocator,
        reader: *std.Io.Reader,
        options: format_m.ReadOptions,
    ) !format_m.Document(*Timeline)
    {
        return try read_document(*Timeline, allocator, reader, options);
    }

    pub fn write(
        allocator: std.mem.Allocator,
        doc: format_m.Document(*Timeline),
        writer: *std.Io.Writer,
        options: format_m.WriteOptions,
    ) !void
    {
        try write_document(
            *Timeline,
            allocator,
            doc,
            options.metadata_mode,
            writer,
        );
    }
};

/// TLCA: collection document in TLA text.
pub const CollectionCodec = struct {
    /// Older versions are written by downgrading the current text.
    pub const Downgrades = versioning.TextDowngrades;

    pub fn read(
        allocator: std.mem.Allocator,
        reader: *std.Io.Reader,
        options: format_m.ReadOptions,
    ) !format_m.Document(*Collection)
    {
        return try read_document(*Collection, allocator, reader, options);
    }

    pub fn write(
        allocator: std.mem.Allocator,
        doc: format_m.Document(*Collection),
        writer: *std.Io.Writer,
        options: format_m.WriteOptions,
    ) !void
    {
        try write_document(
            *Collection,
            allocator,
            doc,
            options.metadata_mode,
            writer,
        );
    }
};

// ----------------------------------------------------------------------------
// Tests
// ----------------------------------------------------------------------------

const topology = @import("topology");

/// Test helper: encode `content` with a codec namespace into an owned
/// buffer.
fn test_encode(
    comptime Codec: type,
    allocator: std.mem.Allocator,
    content: anytype,
    metadata_mode: MetadataMode,
) ![]u8
{
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    try Codec.write(
        allocator,
        .{
            .schema_version = versioning.CURRENT_SCHEMA_VERSION,
            .content = content,
        },
        &out.writer,
        .{ .metadata_mode = metadata_mode },
    );
    return try out.toOwnedSlice();
}

/// The content type (`*Timeline` or `*Collection`) a codec namespace reads.
fn CodecData(
    comptime Codec: type,
) type
{
    const ret = @typeInfo(@TypeOf(Codec.read)).@"fn".return_type.?;
    return @FieldType(@typeInfo(ret).error_union.payload, "content");
}

/// Test helper: decode `bytes` with a codec namespace.
fn test_decode(
    comptime Codec: type,
    allocator: std.mem.Allocator,
    bytes: []const u8,
) !CodecData(Codec)
{
    return try test_decode_with(Codec, allocator, bytes, .{});
}

fn test_decode_with(
    comptime Codec: type,
    allocator: std.mem.Allocator,
    bytes: []const u8,
    options: format_m.ReadOptions,
) !CodecData(Codec)
{
    var reader: std.Io.Reader = .fixed(bytes);
    return (try Codec.read(allocator, &reader, options)).content;
}

/// Test helper: free a decoded `*Timeline` / `*Collection`.
fn test_free(
    allocator: std.mem.Allocator,
    content: anytype,
) void
{
    content.deinit(allocator);
    allocator.destroy(content);
}

/// Test helper: decode the file at `path` with a codec namespace.
fn test_read_file(
    comptime Codec: type,
    allocator: std.mem.Allocator,
    io: std.Io,
    path: []const u8,
) !CodecData(Codec)
{
    const bytes = try std.Io.Dir.cwd().readFileAlloc(
        io,
        path,
        allocator,
        .unlimited,
    );
    defer allocator.free(bytes);
    return try test_decode(Codec, allocator, bytes);
}

fn test_interval(
    start: f64,
    end: f64,
) opentime.ContinuousInterval
{
    return .init(.{ .start = start, .end = end });
}

fn test_json(
    allocator: std.mem.Allocator,
    text: []const u8,
) !std.json.Value
{
    return try std.json.parseFromSliceLeaky(
        std.json.Value,
        allocator,
        text,
        .{},
    );
}

/// Test helper: a handle to a heap copy of `value`.
fn test_handle(
    allocator: std.mem.Allocator,
    value: anytype,
) !Handle
{
    const ptr = try allocator.create(@TypeOf(value));
    ptr.* = value;
    return .init(ptr);
}

/// A timeline that uses every type, field and union variant the format can
/// write, at non-default values (so none is omitted).  Allocate with an
/// arena.
fn coverage_timeline(
    allocator: std.mem.Allocator,
) !*Timeline
{
    const markers = try allocator.dupe(
        Marker,
        &.{
            .{
                .name = "m",
                .marked_range = test_interval(0, 1),
                .color = .blue,
                .comment = "note",
                .maybe_metadata_json = try test_json(
                    allocator,
                    "{\"marker\": 1}",
                ),
            },
        },
    );
    const rate_24: sampling.SampleIndexGenerator = .{
        .sample_rate_hz = .{ .Integer = 24 },
        .start_index = 1,
    };
    const rate_ntsc: sampling.SampleIndexGenerator = .{
        .sample_rate_hz = .{ .Rational = .{ .num = 24000, .den = 1001 } },
    };
    const clip_metadata = try test_json(allocator, "{\"scene\": \"001\"}");

    // one clip per media data reference / domain variant
    const media_variants = [_]MediaReference{
        .{
            .data_reference = .{ .uri = .{ .target_uri = "file:///a.mov" } },
            .maybe_bounds_s = test_interval(0, 10),
            .domain = .picture,
            .maybe_discrete_partition = rate_24,
            .interpolating = .snap,
        },
        .{
            .data_reference = .{
                .signal = .{
                    .signal_generator = .{
                        .frequency_hz = 440,
                        .amplitude = 0.5,
                        .duration_s = .init(2),
                        .signal = .sine,
                    },
                },
            },
            .maybe_bounds_s = test_interval(0, 2),
            .domain = .audio,
            .maybe_discrete_partition = rate_24,
            .bounds_write_policy = .continuous,
        },
        .{
            .data_reference = .{
                .signal = .{
                    .signal_generator = .{
                        .frequency_hz = 1,
                        .duration_s = .init(1),
                        .signal = .ramp,
                    },
                },
            },
            .maybe_bounds_s = null,
            .domain = .time,
        },
        .{
            .data_reference = .{
                .image_sequence = .{
                    .target_url_base = "file:///seq/",
                    .name_prefix = "shot.",
                    .name_suffix = ".exr",
                    .frame_zero_padding = 4,
                    .missing_frame_policy = .hold,
                },
            },
            .maybe_bounds_s = null,
            .domain = .metadata,
        },
        .{
            .data_reference = .null,
            .maybe_bounds_s = null,
            .domain = .{ .other = "custom" },
        },
    };

    var children: std.ArrayList(Handle) = .empty;
    for (media_variants, 0..)
        |media, i|
    {
        try children.append(
            allocator,
            try test_handle(
                allocator,
                Clip{
                    .name = "clip",
                    .maybe_bounds_s = test_interval(0, 1),
                    .bounds_write_policy = (
                        if (i == 0) .discrete else .automatic
                    ),
                    .media = media,
                    // two clips share metadata: stored once
                    .maybe_metadata_json = (
                        if (i < 2) clip_metadata else null
                    ),
                    .markers = markers,
                },
            ),
        );
    }

    try children.append(
        allocator,
        try test_handle(
            allocator,
            schema.Gap{
                .name = "gap",
                .bounds_s = test_interval(0, std.math.inf(f64)),
                .markers = markers,
            },
        ),
    );

    const mappings = [_]topology.Mapping{
        (topology.MappingAffine{
            .input_bounds_val = test_interval(0, 1),
            .input_to_output_xform = .{
                .offset = .init(0.5),
                .scale = .init(2),
            },
        }).mapping(),
        (topology.MappingCurveLinearMonotonic{
            .input_to_output_curve = .{
                .knots = try allocator.dupe(
                    curve.ControlPoint,
                    &.{
                        .init(.{ .in = 1, .out = 3 }),
                        .init(.{ .in = 2, .out = 4 }),
                    },
                ),
            },
        }).mapping(),
        (topology.MappingEmpty{
            .defined_range = test_interval(2, 3),
        }).mapping(),
    };
    try children.append(
        allocator,
        try test_handle(
            allocator,
            schema.Warp{
                .name = "warp",
                .child = children.items[0],
                .transform = .{
                    .mappings = try allocator.dupe(
                        topology.Mapping,
                        &mappings,
                    ),
                },
            },
        ),
    );

    try children.append(
        allocator,
        try test_handle(
            allocator,
            schema.Transition{
                .name = "transition",
                .container = .{
                    .name = "transition container",
                    .maybe_bounds_s = test_interval(0, 1),
                    .children = try allocator.dupe(
                        Handle,
                        children.items[0..1],
                    ),
                    .markers = markers,
                },
                .kind = "dissolve",
                .maybe_bounds_s = test_interval(0, 1),
            },
        ),
    );

    const track = try test_handle(
        allocator,
        schema.Track{
            .name = "track",
            .maybe_bounds_s = test_interval(0, 100),
            .children = children.items,
            .markers = markers,
        },
    );
    const stack = try test_handle(
        allocator,
        Stack{
            .name = "stack",
            .maybe_bounds_s = test_interval(0, 50),
            .children = try allocator.dupe(Handle, &.{track}),
            .markers = markers,
        },
    );

    const result = try allocator.create(Timeline);
    result.* = .{
        .name = "coverage",
        .tracks = .{
            .name = "top",
            .maybe_bounds_s = test_interval(0, 25),
            .children = try allocator.dupe(Handle, &.{stack}),
            .markers = markers,
        },
        .discrete_space_partitions = .{
            .presentation = .{ .picture = rate_ntsc, .audio = rate_24 },
        },
        .markers = markers,
        .metadata_map = try test_json(allocator, "{\"own\": {\"k\": 1}}"),
    };
    return result;
}

/// A collection holding one item of every kind.  Allocate with an arena.
fn coverage_collection(
    allocator: std.mem.Allocator,
) !*Collection
{
    const tl = try coverage_timeline(allocator);
    const stack = tl.tracks.children[0];
    const track = stack.stack.children[0];

    var items: std.ArrayList(Handle) = .empty;
    try items.append(allocator, .init(tl));
    try items.append(allocator, stack);
    try items.append(allocator, track);
    for (track.track.children[4..])
        |child|
    {
        try items.append(allocator, child);
    }

    const result = try allocator.create(Collection);
    result.* = .{
        .name = "coverage",
        .description = "every collection item kind",
        .children = items.items,
        .maybe_metadata_json = try test_json(
            allocator,
            "{\"collection\": true}",
        ),
    };
    return result;
}

/// Serialize `content` (a `*Timeline` or `*Collection`) in every metadata
/// mode and expect each output to read back and re-serialize to the same
/// text.  Returns the hash_reference and inline_metadata outputs
/// concatenated, for coverage checks.  Allocate with an arena.
fn expect_all_modes_round_trip(
    allocator: std.mem.Allocator,
    content: anytype,
) ![]const u8
{
    const Codec = (
        if (@TypeOf(content) == *Collection) CollectionCodec
        else TimelineCodec
    );

    var all: std.Io.Writer.Allocating = .init(allocator);
    for (std.meta.tags(MetadataMode))
        |mode|
    {
        const first = try test_encode(Codec, allocator, content, mode);
        const loaded = test_decode(Codec, allocator, first)
        catch |err| {
            std.debug.print(
                "(metadata mode: {t}) unable to read:\n{s}\n",
                .{ mode, first },
            );
            return err;
        };
        const second = try test_encode(Codec, allocator, loaded, mode);
        std.testing.expectEqualStrings(first, second)
        catch |err| {
            std.debug.print("(metadata mode: {t})\n", .{mode});
            return err;
        };

        if (mode != .no_metadata)
        {
            try all.writer.writeAll(first);
        }
    }
    return all.written();
}

/// True if `text` contains `name` not followed by an identifier character.
fn contains_ident(
    text: []const u8,
    name: []const u8,
) bool
{
    var pos: usize = 0;
    while (std.mem.indexOfPos(u8, text, pos, name))
        |idx|
    {
        const end = idx + name.len;
        if (end == text.len)
        {
            return true;
        }
        switch (text[end]) {
            'a'...'z', 'A'...'Z', '0'...'9', '_' => {},
            else => return true,
        }
        pos = end;
    }
    return false;
}

/// Expect every field (struct) or tag (union, enum) of `T` to appear in
/// `text`, so the coverage samples can't silently miss new fields or
/// variants.
fn expect_all_names_serialized(
    comptime T: type,
    text: []const u8,
) !void
{
    const is_struct = @typeInfo(T) == .@"struct";
    const field_names = switch (@typeInfo(T)) {
        .@"struct" => |info| info.field_names,
        .@"union" => |info| info.field_names,
        .@"enum" => |info| info.field_names,
        else => @compileError("expected a struct, union or enum"),
    };
    inline for (field_names)
        |field_name|
    {
        const needle = (
            if (is_struct) "." ++ comptime file_field_name(field_name) ++ " ="
            else "." ++ field_name
        );
        if (!contains_ident(text, needle))
        {
            std.debug.print(
                "{s}.{s} is not covered by the coverage sample\n",
                .{ @typeName(T), field_name },
            );
            return error.SampleIncomplete;
        }
    }
}

test "tla: every type, field and variant round-trips in every mode"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const tl = try coverage_timeline(allocator);
    const text = try expect_all_modes_round_trip(allocator, tl);

    inline for (
        .{
            TimelineDocument(std.json.ObjectMap),
            Partitions,
            schema.DiscretePartitionDomainMap,
            MarkerFile(std.json.Value),
            ClipFile(std.json.Value),
            MediaReferenceFile,
            schema.MediaDataReference,
            schema.URIReference,
            schema.SignalReference,
            sampling.SignalGenerator,
            @FieldType(sampling.SignalGenerator, "signal"),
            schema.ImageSequenceReference,
            Domain,
            sampling.SampleIndexGenerator,
            sampling.RateSpecifier,
            sampling.URational,
            bounds_m.FileBounds,
            schema.Gap,
            schema.Track,
            Stack,
            schema.Warp,
            schema.Transition,
            topology.Topology,
            topology.Mapping,
            topology.MappingEmpty,
            topology.MappingAffine,
            topology.MappingCurveLinearMonotonic,
            curve.Linear.Monotonic,
            opentime.AffineTransform1D,
        },
    ) |T|
    {
        try expect_all_names_serialized(T, text);
    }
}

test "tla: data the v1 writers dropped is kept"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const original = try coverage_timeline(allocator);
    const text = try test_encode(
        TimelineCodec,
        allocator,
        original,
        .hash_reference,
    );
    const tl = try test_decode(TimelineCodec, allocator, text);

    // the timeline's own stack
    try std.testing.expectEqualStrings("top", tl.tracks.name);
    try std.testing.expectEqual(25, tl.tracks.maybe_bounds_s.?.end.as(f64));
    try std.testing.expectEqual(1, tl.tracks.markers.len);

    // track and stack bounds
    const stack = tl.tracks.children[0].stack;
    try std.testing.expectEqual(50, stack.maybe_bounds_s.?.end.as(f64));
    const track = stack.children[0].track;
    try std.testing.expectEqual(100, track.maybe_bounds_s.?.end.as(f64));

    // marker metadata
    try std.testing.expectEqual(
        1,
        tl.markers[0].maybe_metadata_json.?.object.get("marker").?.integer,
    );

    // the signal generator's amplitude and duration
    const sine = track.children[1].clip.media.data_reference.signal;
    try std.testing.expectEqual(0.5, sine.signal_generator.amplitude);
    try std.testing.expectEqual(2, sine.signal_generator.duration_s.as(f64));

    // an empty mapping's range
    const warp = track.children[6].warp;
    const empty = warp.transform.mappings[2].empty;
    try std.testing.expectEqual(3, empty.defined_range.end.as(f64));

    // policies and the timeline's own metadata
    try std.testing.expectEqual(
        schema.BoundsWritePolicy.discrete,
        track.children[0].clip.bounds_write_policy,
    );
    try std.testing.expect(tl.metadata_map.?.object.get("own") != null);

    // shared clip metadata is stored once
    try std.testing.expectEqual(
        1,
        std.mem.count(u8, text, "\"scene\""),
    );
}

test "tla: fixtures round-trip in every metadata mode"
{
    const io = std.testing.io;

    const fixtures = [_][]const u8{
        "test_files/just_clip_ntsc.tla",
        "test_files/just_clip_with_metadata.tla",
        "test_files/just_transition.tla",
        "test_files/just_warp.tla",
        "test_files/just_warp_bez.tla",
        "test_files/just_warp_linear.tla",
        "test_files/simple_cut_with_markers.tla",
        "test_files/simple_cut_with_media.tla",
        "test_files/simple_cut_with_metadata.tla",
        "test_files/simple_image_sequence.tla",
        "test_files/single_discrete_clip.tla",
        "test_files/warp_on_warp.tla",
        "otio_sample_data/generator_reference_test.tla",
        "otio_sample_data/mixed_tracks.tla",
        "otio_sample_data/nested_example.tla",
        "otio_sample_data/transition.tla",
    };

    for (fixtures)
        |path|
    {
        var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer arena.deinit();
        const allocator = arena.allocator();

        const tl = test_read_file(TimelineCodec, allocator, io, path)
        catch |err| {
            std.debug.print("unable to read {s}: {t}\n", .{ path, err });
            return err;
        };
        _ = expect_all_modes_round_trip(allocator, tl)
        catch |err| {
            std.debug.print("(fixture: {s})\n", .{path});
            return err;
        };
    }
}

test "tlca: every collection item kind round-trips in every mode"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const collection = try coverage_collection(allocator);
    const text = try expect_all_modes_round_trip(allocator, collection);

    try expect_all_names_serialized(
        CollectionDocument(std.json.ObjectMap),
        text,
    );
    try expect_all_names_serialized(TimelineFile(std.json.ObjectMap), text);
    inline for (.{ "clip", "gap", "track", "stack", "warp", "transition", "timeline" })
        |tag|
    {
        try std.testing.expect(contains_ident(text, "." ++ tag ++ "("));
    }

    // the collection's own metadata and the nested timeline's
    const loaded = try test_decode(
        CollectionCodec,
        allocator,
        try test_encode(CollectionCodec, allocator, collection, .hash_reference),
    );
    try std.testing.expect(
        loaded.maybe_metadata_json.?.object.get("collection") != null,
    );
    try std.testing.expect(
        loaded.children[0].timeline.metadata_map.?.object.get("own") != null,
    );
}

test "tlca: fixtures round-trip in every metadata mode"
{
    const io = std.testing.io;

    const fixtures = [_][]const u8{
        "test_files/collection_with_metadata.tlca",
        "test_files/sample_collection.tlca",
    };

    for (fixtures)
        |path|
    {
        var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer arena.deinit();
        const allocator = arena.allocator();

        const collection = test_read_file(
            CollectionCodec,
            allocator,
            io,
            path,
        )
        catch |err| {
            std.debug.print("unable to read {s}: {t}\n", .{ path, err });
            return err;
        };
        _ = expect_all_modes_round_trip(allocator, collection)
        catch |err| {
            std.debug.print("(fixture: {s})\n", .{path});
            return err;
        };
    }
}

test "tla: reading owns its memory and leaks nothing"
{
    const allocator = std.testing.allocator;

    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const text = try test_encode(
        TimelineCodec,
        arena.allocator(),
        try coverage_timeline(arena.allocator()),
        .hash_reference,
    );

    inline for (.{ .all, .all_except_metadata })
        |filter|
    {
        const tl = try test_decode_with(
            TimelineCodec,
            allocator,
            text,
            .{ .content_filter = filter },
        );
        defer test_free(allocator, tl);
        try std.testing.expectEqualStrings("coverage", tl.name);
        try std.testing.expectEqual(
            filter == .all,
            tl.metadata_map != null,
        );
    }

    const collection_text = try test_encode(
        CollectionCodec,
        arena.allocator(),
        try coverage_collection(arena.allocator()),
        .inline_metadata,
    );
    const collection = try test_decode(
        CollectionCodec,
        allocator,
        collection_text,
    );
    defer test_free(allocator, collection);
    try std.testing.expectEqual(7, collection.children.len);
}

test "tla: all_except_metadata skips the metadata map"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    // metadata_map exercises every kind of nesting skipping has to handle
    // (including values only valid outside metadata), and the structure
    // comes after it
    const source = std.fmt.comptimePrint(
        \\.schema_version = {d},
        \\.name = "WithMetadata",
        \\.metadata_map = {{
        \\    "46ce2bb4fbd1c246": {{
        \\        "nested": {{ "a": [1, 2.5, inf, -inf, nan, null, true] }},
        \\        "struct_like": .{{ .x = "y", .z = [] }},
        \\        "tagged": .some_tag(.{{ .v = [{{}}, [], .x(1)] }}),
        \\        "enum": .plain_enum,
        \\        "text": "brackets in strings: }} ] ) {{",
        \\        "lines":
        \\            \\line one }}
        \\            \\line two
        \\        ,
        \\    }},
        \\}},
        \\.tracks = .{{ .children = [] }},
        \\.markers = [
        \\    .{{ .name = "m1", .marked_range = [0, 1], .color = .green }},
        \\],
        \\
    ,
        .{versioning.CURRENT_SCHEMA_VERSION},
    );

    const no_md = try test_decode_with(
        TimelineCodec,
        allocator,
        source,
        .{ .content_filter = .all_except_metadata },
    );
    try std.testing.expectEqualStrings("WithMetadata", no_md.name);
    try std.testing.expect(no_md.metadata_map == null);
    try std.testing.expectEqual(1, no_md.markers.len);
    try std.testing.expectEqual(schema.MarkerColor.green, no_md.markers[0].color);

    // a full read rejects the non-metadata values that skipping tolerates
    try std.testing.expectError(
        error.InvalidMetadataValue,
        test_decode(TimelineCodec, allocator, source),
    );
}

test "tla: every metadata mode keeps markers"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const tl = try coverage_timeline(allocator);
    const hashed = try test_encode(TimelineCodec, allocator, tl, .hash_reference);
    const expected = std.mem.count(u8, hashed, ".marked_range");
    try std.testing.expect(expected > 0);

    inline for (.{ .inline_metadata, .no_metadata })
        |mode|
    {
        const written = try test_encode(TimelineCodec, allocator, tl, mode);
        try std.testing.expectEqual(
            expected,
            std.mem.count(u8, written, ".marked_range"),
        );
    }
}

test "tla: inline metadata reads back like hash references"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    inline for (.{ TimelineCodec, CollectionCodec })
        |Codec|
    {
        const original = (
            if (Codec == TimelineCodec) try coverage_timeline(allocator)
            else try coverage_collection(allocator)
        );
        const hashed = try test_encode(Codec, allocator, original, .hash_reference);
        const inlined = try test_encode(
            Codec,
            allocator,
            original,
            .inline_metadata,
        );
        try std.testing.expectEqual(0, std.mem.count(u8, inlined, "metadata_hash"));
        try std.testing.expect(std.mem.count(u8, inlined, ".metadata = ") > 0);

        // read back inline, the metadata is written by hash as before
        const folded = try test_decode(Codec, allocator, inlined);
        try std.testing.expectEqualStrings(
            hashed,
            try test_encode(Codec, allocator, folded, .hash_reference),
        );
    }
}

test "tla: inline clip metadata with content filters and conflicts"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const original = try test_encode(
        TimelineCodec,
        allocator,
        try coverage_timeline(allocator),
        .hash_reference,
    );
    const hash_start = std.mem.indexOf(u8, original, ".metadata_hash = ").?;
    const hash_end = std.mem.indexOfScalarPos(u8, original, hash_start, ',').?;
    const hash_line = original[hash_start .. hash_end + 1];
    const inline_line = ".metadata = { \"note\": \"inline\" },";

    // the first clip's metadata, inline
    const inline_source = try std.mem.concat(
        allocator,
        u8,
        &.{ original[0..hash_start], inline_line, original[hash_end + 1 ..] },
    );
    const tl = try test_decode(TimelineCodec, allocator, inline_source);
    const clip = tl.tracks.children[0].stack.children[0].track.children[0].clip;
    try std.testing.expectEqualStrings(
        "inline",
        clip.maybe_metadata_json.?.object.get("note").?.string,
    );

    const no_md = try test_decode_with(
        TimelineCodec,
        allocator,
        inline_source,
        .{ .content_filter = .all_except_metadata },
    );
    const no_md_clip = (
        no_md.tracks.children[0].stack.children[0].track.children[0].clip
    );
    try std.testing.expect(no_md_clip.maybe_metadata_json == null);

    // a hash and an inline value on one clip is rejected, leaking nothing
    const both_source = try std.mem.concat(
        allocator,
        u8,
        &.{
            original[0..hash_start],
            hash_line,
            inline_line,
            original[hash_end + 1 ..],
        },
    );
    inline for (.{ .all, .all_except_metadata })
        |filter|
    {
        try std.testing.expectError(
            error.ConflictingClipMetadata,
            test_decode_with(
                TimelineCodec,
                std.testing.allocator,
                both_source,
                .{ .content_filter = filter },
            ),
        );
    }

    // an unknown hash is rejected
    const unknown_source = try std.mem.replaceOwned(
        u8,
        allocator,
        original,
        hash_line,
        ".metadata_hash = \"0000000000000000\",",
    );
    try std.testing.expectError(
        error.UnknownMetadataHash,
        test_decode_with(TimelineCodec, std.testing.allocator, unknown_source, .{}),
    );
}

test "tla: a metadata map after the clips is still read"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const tl = try coverage_timeline(allocator);
    const original = try test_encode(TimelineCodec, allocator, tl, .hash_reference);

    // move the `.metadata_map = {...},` field to the end
    const start = std.mem.indexOf(u8, original, ".metadata_map = ").?;
    const end = std.mem.indexOfPos(u8, original, start, "\n}").? + "\n},\n".len;
    const moved = try std.mem.concat(
        allocator,
        u8,
        &.{ original[0..start], original[end..], original[start..end] },
    );
    const loaded = try test_decode(TimelineCodec, allocator, moved);
    try std.testing.expectEqualStrings(
        original,
        try test_encode(TimelineCodec, allocator, loaded, .hash_reference),
    );
}

/// Made-up text step for a fake schema version 2 that renames marker
/// `color` to `marker_color`.
fn fake_upgrade_marker_color(
    allocator: std.mem.Allocator,
    doc: *versioning.TextDocument,
) anyerror!void
{
    doc.bytes = try std.mem.replaceOwned(
        u8,
        allocator,
        doc.bytes,
        ".color = ",
        ".marker_color = ",
    );
}

/// The reverse of `fake_upgrade_marker_color`.
fn fake_downgrade_marker_color(
    allocator: std.mem.Allocator,
    doc: *versioning.TextDocument,
) anyerror!void
{
    doc.bytes = try std.mem.replaceOwned(
        u8,
        allocator,
        doc.bytes,
        ".marker_color = ",
        ".color = ",
    );
}

const FakeTextUpgrades = versioning.TransformTable(
    versioning.TextDocument,
    .upgrade,
    &.{
        .{
            .from = 1,
            .to = 2,
            .change = .{ .transform = fake_upgrade_marker_color },
        },
    },
);

const FakeTextDowngrades = versioning.TransformTable(
    versioning.TextDocument,
    .downgrade,
    &.{
        .{
            .from = 2,
            .to = 1,
            .change = .{ .transform = fake_downgrade_marker_color },
        },
    },
);

test "tla: text steps upgrade older documents before parsing"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const v1: [:0]const u8 =
        \\.schema_version = 1,
        \\.name = "v1 file with \".color = \" in a string",
        \\.markers = [
        \\    .{ .marked_range = [0, 1], .color = "red" },
        \\],
        \\
    ;

    const upgraded = try upgrade_text(FakeTextUpgrades, 2, allocator, v1, 1);
    try std.testing.expectEqual(2, try text_schema_version(allocator, upgraded));
    try std.testing.expect(
        std.mem.indexOf(u8, upgraded, ".marker_color = \"red\"") != null,
    );

    // text already at the current version is used as is
    try std.testing.expectEqual(
        upgraded.ptr,
        (try upgrade_text(FakeTextUpgrades, 2, allocator, upgraded, 1)).ptr,
    );

    // too new, too old, unversioned
    try std.testing.expectError(
        error.SchemaVersionNewerThanSupported,
        upgrade_text(FakeTextUpgrades, 0, allocator, v1, 0),
    );
    try std.testing.expectError(
        error.UpgradeNotSupported,
        upgrade_text(FakeTextUpgrades, 2, allocator, v1, 2),
    );
    try std.testing.expectError(
        error.MissingField,
        upgrade_text(FakeTextUpgrades, 2, allocator, ".name = \"\",", 1),
    );

    // and back down again
    const downgraded = try downgrade_text(
        FakeTextDowngrades,
        2,
        allocator,
        upgraded,
        1,
    );
    try std.testing.expectEqualStrings(v1, downgraded);
}

test "tla: the current version reads and writes without text steps"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const tl = try coverage_timeline(allocator);
    const text = try test_encode(TimelineCodec, allocator, tl, .hash_reference);
    try std.testing.expect(
        std.mem.startsWith(
            u8,
            text,
            std.fmt.comptimePrint(
                ".schema_version = {d},\n",
                .{versioning.CURRENT_SCHEMA_VERSION},
            ),
        ),
    );

    // a newer document is rejected before parsing
    const newer = try with_schema_version(
        allocator,
        text,
        versioning.CURRENT_SCHEMA_VERSION + 1,
    );
    try std.testing.expectError(
        error.SchemaVersionNewerThanSupported,
        test_decode(TimelineCodec, allocator, newer),
    );
}
