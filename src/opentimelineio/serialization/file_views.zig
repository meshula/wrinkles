//! File views and (de)serialization rules shared by the TLA and TLB codecs.
//!
//! Both codecs write the schema types by reflection (`tla_text`,
//! `tlb_reflect`), with the same general rules (`file_field_name`,
//! `FileType`) and the same two deliberate conversions, so the formats
//! cannot drift apart:
//! - clip and media bounds are `.discrete([i, j])` (sample indices of the
//!   media's discrete partition) or `.continuous([a, b])`, following
//!   `schema.BoundsWritePolicy` (bounds.zig)
//! - clip and marker metadata is stored once per content hash in the
//!   document's metadata map and referenced by `metadata_hash`; or inline
//!   (`.inline_metadata`), or not at all (`.no_metadata`)
//!
//! `WriteRules` / `ReadRules` implement the rules interface of both
//! `tla_text` (see `tla_text.NoRules`) and `tlb_reflect`.

const std = @import("std");

const opentime = @import("opentime");
const sampling = @import("sampling");
const curve = @import("curve");

const schema = @import("../schema.zig");

const format_m = @import("format.zig");
const tla_text = @import("tla_text.zig");
const bounds_m = @import("bounds.zig");
const reflect = @import("reflect.zig");
const metadata_map = @import("metadata_map.zig");

const Timeline = schema.Timeline;
const Collection = schema.Collection;
const Clip = schema.Clip;
const MediaReference = schema.MediaReference;
const Marker = schema.Marker;
const Stack = schema.Stack;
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
pub fn file_field_name(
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
/// discard them while parsing).  `Hash` is the type of a clip's or
/// marker's reference to its metadata (`[]const u8` key in text, `u64` in
/// binary).
pub fn FileType(
    comptime T: type,
    comptime Meta: type,
    comptime Map: type,
    comptime Hash: type,
) type
{
    return switch (T) {
        opentime.Ordinate => f64,
        opentime.ContinuousInterval, curve.ControlPoint => [2]f64,
        MediaReference => MediaReferenceFile,
        Clip => ClipFile(Meta, Hash),
        Marker => MarkerFile(Meta, Hash),
        Timeline => TimelineFile(Map),
        else => T,
    };
}

/// A clip as written: bounds in file form, metadata by hash (or inline).
pub fn ClipFile(
    comptime Meta: type,
    comptime Hash: type,
) type
{
    return struct {
        name: []const u8 = "",
        maybe_bounds_s: ?bounds_m.FileBounds = null,
        media: MediaReference,
        /// Key of the clip's metadata in the document's `metadata_map`.
        maybe_metadata_hash: ?Hash = null,
        /// The clip's metadata stored inline instead.
        maybe_metadata: ?Meta = null,
        markers: []Marker = &.{},
    };
}

/// A media reference as written: bounds in file form.
pub const MediaReferenceFile = struct {
    data_reference: schema.MediaDataReference,
    maybe_bounds_s: ?bounds_m.FileBounds = null,
    domain: Domain,
    maybe_discrete_partition: ?sampling.SampleIndexGenerator = null,
    interpolating: schema.ResamplingBehavior = .default_from_domain,
};

/// A marker as written: metadata by hash (or inline).
pub fn MarkerFile(
    comptime Meta: type,
    comptime Hash: type,
) type
{
    return struct {
        name: []const u8 = "",
        marked_range: opentime.ContinuousInterval,
        color: schema.MarkerColor = .red,
        comment: []const u8 = "",
        maybe_metadata_hash: ?Hash = null,
        maybe_metadata: ?Meta = null,
    };
}

/// A timeline nested in a collection; its own metadata entries are stored
/// inline.
pub fn TimelineFile(
    comptime Map: type,
) type
{
    return struct {
        name: []const u8 = "",
        maybe_metadata_map: ?Map = null,
        tracks: Stack = .empty,
        discrete_space_partitions: Partitions = .no_discretizations,
        markers: []Marker = &.{},
    };
}

/// The type of a document's root `metadata_map` while parsing: handing the
/// parsed map to the `ReadRules` (`from_file`) lets the clips after it
/// resolve their hashes in the same pass.
pub const RootMap = struct {};

// ----------------------------------------------------------------------------
// Writing rules
// ----------------------------------------------------------------------------

/// The rules for writing text (references to metadata are hex keys).
pub const WriteRules = WriteRulesFor([]const u8);

/// `tla_text` rules for writing (see `FileType`).  Clip and marker
/// metadata is added to `collector`'s map as it is written, and referred
/// to by a `Hash`: `[]const u8` (the key) or `u64` (see
/// `metadata_map.key_to_hash`).
pub fn WriteRulesFor(
    comptime Hash: type,
) type
{
    return struct {
        const Self = @This();

        scratch: std.mem.Allocator,
        metadata_mode: MetadataMode,
        collector: metadata_map.Collector,

        /// Map a Zig field to its serialized name, dropping a leading
        /// `maybe_`.
        pub fn field_name(
            comptime name: []const u8,
        ) []const u8
        {
            return file_field_name(name);
        }

        pub const omit_defaults = true;

        /// Choose the serialized type for T using this writer's metadata hash
        /// type.
        pub fn File(
            comptime T: type,
        ) type
        {
            return FileType(T, std.json.Value, std.json.ObjectMap, Hash);
        }

        /// Convert a schema value to its file representation and collect
        /// referenced metadata.
        pub fn to_file(
            self: *Self,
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
                curve.ControlPoint => .{
                    value.in.as(f64),
                    value.out.as(f64),
                },
                MediaReference => .{
                    .data_reference = value.data_reference,
                    .maybe_bounds_s = try bounds_m.to_file(
                        value.maybe_bounds_s,
                        value.maybe_discrete_partition,
                        value.bounds_write_policy,
                    ),
                    .domain = value.domain,
                    .maybe_discrete_partition = value.maybe_discrete_partition,
                    .interpolating = value.interpolating,
                },
                Clip => clip_blk: {
                    var file: File(Clip) = .{
                        .name = value.name,
                        .maybe_bounds_s = try bounds_m.to_file(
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
                    .maybe_metadata_map = (
                        if (self.metadata_mode == .no_metadata) null
                        else metadata_map.own_entries(
                            value.maybe_metadata_map,
                        )
                    ),
                    .tracks = value.tracks,
                    .discrete_space_partitions = (
                        value.discrete_space_partitions
                    ),
                    .markers = value.markers,
                },
                else => unreachable,
            };
        }

        /// Store `maybe_json` on a clip or marker view as the metadata mode
        /// says.
        fn set_metadata(
            self: *Self,
            file: anytype,
            maybe_json: ?std.json.Value,
        ) error{OutOfMemory}!void
        {
            const json = maybe_json orelse return;
            switch (self.metadata_mode) {
                .hash_reference => {
                    const key = try self.collector.add(json);
                    file.maybe_metadata_hash = switch (Hash) {
                        u64 => metadata_map.key_to_hash(key).?,
                        else => key,
                    };
                },
                .inline_metadata => file.maybe_metadata = json,
                .no_metadata => {},
            }
        }
    };
}

// ----------------------------------------------------------------------------
// Reading rules
// ----------------------------------------------------------------------------

/// The rules for reading text (references to metadata are hex keys).
pub fn ReadRules(
    comptime skip: bool,
) type
{
    return ReadRulesFor(skip, []const u8);
}

/// `tla_text` rules for reading (see `FileType`).  With `skip`, metadata
/// is consumed without being built.  `Hash` is the type of the references
/// to metadata (see `WriteRulesFor`).
pub fn ReadRulesFor(
    comptime skip: bool,
    comptime Hash: type,
) type
{
    const Meta = if (skip) SkippedValue else std.json.Value;
    const Map = if (skip) SkippedValue else std.json.ObjectMap;

    return struct {
        resolver: metadata_map.Resolver,
        map_seen: bool = false,

        const Self = @This();

        /// Metadata is allocated with the caller's allocator (see
        /// `tla_text.json_allocator`), and handed to the result.
        pub fn json_allocator(
            self: *const Self,
        ) std.mem.Allocator
        {
            return self.resolver.allocator;
        }

        /// Map a Zig field to the name expected in the input document.
        pub fn field_name(
            comptime name: []const u8,
        ) []const u8
        {
            return file_field_name(name);
        }

        pub const omit_defaults = true;

        /// Select the input representation for T, including the root metadata
        /// map.
        pub fn File(
            comptime T: type,
        ) type
        {
            if (T == RootMap)
            {
                return Map;
            }
            return FileType(T, Meta, Map, Hash);
        }

        /// Reconstruct a schema value and resolve its metadata according to
        /// the read filter.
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
                        if (self.map_seen)
                        {
                            // read ahead of the parse (see `parse_content`)
                            reflect.free_json(
                                std.json.ObjectMap,
                                self.resolver.allocator,
                                file,
                            );
                        }
                        else
                        {
                            self.resolver.maybe_map = file;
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
                        file.maybe_bounds_s,
                        file.maybe_discrete_partition,
                    ),
                    .bounds_write_policy = bounds_m.policy_of(
                        file.maybe_bounds_s,
                    ),
                    .domain = file.domain,
                    .maybe_discrete_partition = file.maybe_discrete_partition,
                    .interpolating = file.interpolating,
                },
                Clip => .{
                    .name = file.name,
                    .maybe_bounds_s = try bounds_m.from_file(
                        file.maybe_bounds_s,
                        file.media.maybe_discrete_partition,
                    ),
                    .bounds_write_policy = bounds_m.policy_of(
                        file.maybe_bounds_s,
                    ),
                    .media = file.media,
                    .maybe_metadata_json = try self.metadata(
                        file.maybe_metadata_hash,
                        file.maybe_metadata,
                    ),
                    .markers = file.markers,
                },
                Marker => .{
                    .name = file.name,
                    .marked_range = file.marked_range,
                    .color = file.color,
                    .comment = file.comment,
                    .maybe_metadata_json = try self.metadata(
                        file.maybe_metadata_hash,
                        file.maybe_metadata,
                    ),
                },
                Timeline => .{
                    .name = file.name,
                    .tracks = file.tracks,
                    .discrete_space_partitions = file.discrete_space_partitions,
                    .markers = file.markers,
                    .maybe_metadata_map = (
                        if (skip) null
                        else if (file.maybe_metadata_map)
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
        /// the document's map (see `metadata_map.Resolver`).
        fn metadata(
            self: *Self,
            maybe_hash: ?Hash,
            maybe_inline: ?Meta,
        ) tla_text.ConversionError!?std.json.Value
        {
            if (skip)
            {
                if (
                    maybe_hash != null
                    and maybe_inline != null
                )
                {
                    return error.ConflictingClipMetadata;
                }
                return null;
            }
            else
            {
                const hash = (
                    maybe_hash
                    orelse {
                        return try self.resolver.resolve(null, maybe_inline);
                    }
                );
                if (Hash == u64)
                {
                    const key = metadata_map.hash_to_key(hash);
                    return try self.resolver.resolve(&key, maybe_inline);
                }
                return try self.resolver.resolve(hash, maybe_inline);
            }
        }
    };
}
