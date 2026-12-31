//! Binary serialization (TLB / TLCB) of the OTIO schema types.
//!
//! The binary twin of the TLA text format: the same schema types and file
//! views (`file_views.zig`), written by reflection (`tlb_reflect.zig`) on
//! top of the wire primitives of `tlb_wire.zig`.  A document's clip and
//! marker metadata is stored once per content hash in the document's
//! metadata map (see `metadata_map.zig`), in a separate segment after the
//! document.
//!
//! File format (version 2):
//!   Bytes 0-3:   Magic number "OTLB" (timelines) or "TLCB" (collections)
//!   Bytes 4-7:   Format version (u32 big-endian) - version 2
//!   Bytes 8-15:  Metadata offset (u64 big-endian) - byte offset where the
//!                metadata segment starts; 0 if there is none
//!   Bytes 16+:   the document: a struct block (`TimelineDoc` /
//!                `CollectionDoc`), then the metadata map (see
//!                `tlb_reflect.zig` for the encoding)
//!
//! The metadata offset lets readers skip the metadata segment without
//! parsing it, a significant gain for large files with extensive metadata
//! (e.g., AAF imports).
//!
//! Version 1 files were FlatBuffers; they are no longer readable
//! (`error.LegacyFlatBuffersFormat`): convert them with an older release or
//! regenerate them from their TLA text.
//!
//! Codec interface (see adapter.zig):
//!   `TimelineCodec.read` / `.write`   - .tlb
//!   `CollectionCodec.read` / `.write` - .tlcb

const std = @import("std");
const build_options = @import("build_options");

const schema = @import("../schema.zig");

// local
const versioning = @import("versioning.zig");
const format_m = @import("format.zig");
const reflect = @import("reflect.zig");
const views = @import("file_views.zig");
const tlb_reflect = @import("tlb_reflect.zig");

const Allocator = std.mem.Allocator;

const Timeline = schema.Timeline;
const Collection = schema.Collection;
const Stack = schema.Stack;
const Marker = schema.Marker;
const Handle = schema.references.CompositionItemHandle;
const Partitions = @FieldType(Timeline, "discrete_space_partitions");

// ----------------------------------------------------------------------------
// File Format Constants
// ----------------------------------------------------------------------------

pub const TLB_MAGIC: [4]u8 = .{ 'O', 'T', 'L', 'B' };
pub const TLCB_MAGIC: [4]u8 = .{ 'T', 'L', 'C', 'B' };

/// The magic number of FlatBuffers timelines (format version 1).
const LEGACY_TLB_MAGIC: [4]u8 = .{ 'O', 'T', 'F', 'B' };

pub const TLB_FORMAT_VERSION: u32 = 2;
pub const TLB_HEADER_SIZE: usize = 16;

/// Oldest schema version a TLB/TLCB document can have and still be read by
/// this (current) reader.
///
/// Struct fields are tagged (see `tlb_reflect.zig`), so a schema version
/// change that only appends fields keeps older documents readable, and this
/// stays put.  A change that is not compatible must keep a copy of the old
/// document types, convert older documents with it, and raise this.  Older
/// versions cannot be written as TLB.
pub const OLDEST_READABLE_SCHEMA_VERSION: u32 = 2;

/// Reject a document whose schema version this reader cannot read (see
/// `OLDEST_READABLE_SCHEMA_VERSION`).
fn check_readable_version(
    version: u32,
) !void
{
    if (version > versioning.CURRENT_SCHEMA_VERSION)
    {
        return error.SchemaVersionNewerThanSupported;
    }
    if (version < OLDEST_READABLE_SCHEMA_VERSION)
    {
        return error.UpgradeNotSupported;
    }
}

// ----------------------------------------------------------------------------
// Header
// ----------------------------------------------------------------------------

const HeaderInfo = struct {
    version: u32,
    metadata_offset: u64,
};

fn write_header(
    writer: *std.Io.Writer,
    magic: [4]u8,
    metadata_offset: u64,
) !void
{
    try writer.writeAll(&magic);
    try writer.writeInt(u32, TLB_FORMAT_VERSION, .big);
    try writer.writeInt(u64, metadata_offset, .big);
}

fn read_header(
    data: []const u8,
    magic: [4]u8,
) !HeaderInfo
{
    if (data.len < TLB_HEADER_SIZE)
    {
        return error.InvalidData;
    }
    if (std.mem.eql(u8, data[0..4], &LEGACY_TLB_MAGIC))
    {
        return error.LegacyFlatBuffersFormat;
    }
    if (!std.mem.eql(u8, data[0..4], &magic))
    {
        return error.InvalidData;
    }

    const version = std.mem.readInt(u32, data[4..8], .big);
    if (version == 1)
    {
        // collections kept their magic number
        return error.LegacyFlatBuffersFormat;
    }
    if (version != TLB_FORMAT_VERSION)
    {
        return error.UnsupportedVersion;
    }
    const metadata_offset = std.mem.readInt(u64, data[8..16], .big);
    return .{ .version = version, .metadata_offset = metadata_offset };
}

// ----------------------------------------------------------------------------
// Documents
// ----------------------------------------------------------------------------

/// A TLB document's root: the timeline without its metadata map, which is
/// stored in its own segment.
const TimelineDoc = struct {
    schema_version: u32,
    name: []const u8 = "",
    tracks: Stack = .empty,
    discrete_space_partitions: Partitions = .no_discretizations,
    markers: []Marker = &.{},
};

/// A TLCB document's root: the collection without its metadata map.
const CollectionDoc = struct {
    schema_version: u32,
    name: []const u8 = "",
    description: []const u8 = "",
    children: []Handle = &.{},
};

fn DocType(
    comptime Content: type,
) type
{
    return (
        if (Content == *Collection) CollectionDoc
        else TimelineDoc
    );
}

fn magic_of(
    comptime Content: type,
) [4]u8
{
    return (
        if (Content == *Collection) TLCB_MAGIC
        else TLB_MAGIC
    );
}

// ----------------------------------------------------------------------------
// Writing
// ----------------------------------------------------------------------------

/// Write `doc` (a `*Timeline` or `*Collection` document): the header, the
/// document, then the metadata map if there is any.  The document is
/// written first, collecting the metadata map as clips and markers are
/// written (see `views.WriteRulesFor(u64)`).
fn write_document(
    comptime Content: type,
    allocator: Allocator,
    doc: format_m.Document(Content),
    metadata_mode: format_m.WriteOptions.MetadataMode,
    writer: *std.Io.Writer,
) !void
{
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const scratch = arena.allocator();

    const is_collection = Content == *Collection;
    const content = doc.content;

    var rules: views.WriteRulesFor(u64) = .{
        .scratch = scratch,
        .metadata_mode = metadata_mode,
        .collector = .{ .scratch = scratch },
    };

    var out: std.Io.Writer.Allocating = .init(scratch);
    // the header is patched in at the end
    try out.writer.splatByteAll(0, TLB_HEADER_SIZE);

    const current = versioning.CURRENT_SCHEMA_VERSION;
    if (is_collection)
    {
        const body: CollectionDoc = .{
            .schema_version = current,
            .name = content.name,
            .description = content.description,
            .children = content.children,
        };
        try tlb_reflect.write_with(&out, body, &rules);
    }
    else
    {
        const body: TimelineDoc = .{
            .schema_version = current,
            .name = content.name,
            .tracks = content.tracks,
            .discrete_space_partitions = content.discrete_space_partitions,
            .markers = content.markers,
        };
        try tlb_reflect.write_with(&out, body, &rules);
    }
    const document_end = out.written().len;

    if (metadata_mode != .no_metadata)
    {
        try rules.collector.add_own(
            if (is_collection) content.maybe_metadata_json
            else content.maybe_metadata_map,
        );
    }
    var metadata_offset: u64 = 0;
    if (rules.collector.result())
        |map|
    {
        metadata_offset = document_end;
        try tlb_reflect.write_with(&out, map, &rules);
    }

    var header: std.Io.Writer = .fixed(out.written()[0..TLB_HEADER_SIZE]);
    try write_header(&header, magic_of(Content), metadata_offset);
    try writer.writeAll(out.written());
}

// ----------------------------------------------------------------------------
// Reading
// ----------------------------------------------------------------------------

/// Parse the document in `data` as `Content`, into `scratch`, except for
/// metadata, which is allocated with `allocator` and owned by the result
/// (each value exactly once; see `metadata_map.Resolver`).  The rest points
/// into `data` and `scratch`.  With `skip`, the metadata segment is not
/// read at all.
fn parse_content(
    comptime Content: type,
    comptime skip: bool,
    allocator: Allocator,
    scratch: Allocator,
    document: []const u8,
    maybe_metadata: ?[]const u8,
) !Content
{
    const is_collection = Content == *Collection;
    const Doc = DocType(Content);

    var rules: views.ReadRulesFor(skip, u64) = .{
        .resolver = .{ .allocator = allocator, .scratch = scratch },
    };
    errdefer rules.resolver.deinit();

    if (!skip)
    {
        if (maybe_metadata)
            |metadata|
        {
            rules.resolver.maybe_map = try tlb_reflect.parse_with(
                std.json.ObjectMap,
                scratch,
                metadata,
                &rules,
            );
        }
    }

    const parsed = try tlb_reflect.parse_with(
        Doc,
        scratch,
        document,
        &rules,
    );
    errdefer reflect.free_json(Doc, allocator, parsed);

    // allocate before taking the metadata, so a failure here leaves the
    // resolver owning it
    const result = try scratch.create(@typeInfo(Content).pointer.child);
    const own = try rules.resolver.take_unreferenced();
    result.* = (
        if (is_collection) .{
            .name = parsed.name,
            .description = parsed.description,
            .children = parsed.children,
            .maybe_metadata_json = own,
        }
        else .{
            .name = parsed.name,
            .tracks = parsed.tracks,
            .discrete_space_partitions = parsed.discrete_space_partitions,
            .markers = parsed.markers,
            .maybe_metadata_map = own,
        }
    );
    return result;
}

/// Read a TLB/TLCB document.  The result owns all of its memory (parsing
/// happens in a scratch arena, then the result is deep-copied; the
/// metadata is parsed straight into `allocator` and moved into the copy).
/// A rejected document leaks nothing.
fn read_document(
    comptime Content: type,
    allocator: Allocator,
    data: []const u8,
    content_filter: format_m.ReadOptions.ContentFilter,
) !format_m.Document(Content)
{
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const scratch = arena.allocator();

    const header = try read_header(data, magic_of(Content));
    // A non-zero offset must point past the header and inside the file;
    // otherwise a file truncated in its metadata segment would silently
    // drop root-level metadata.
    if (
        header.metadata_offset != 0
        and (
            header.metadata_offset <= TLB_HEADER_SIZE
            or header.metadata_offset >= data.len
        )
    )
    {
        return error.InvalidData;
    }
    const has_metadata = header.metadata_offset != 0;
    const document_end: usize = (
        if (has_metadata) @intCast(header.metadata_offset) else data.len
    );
    const document = data[TLB_HEADER_SIZE..document_end];
    const maybe_metadata: ?[]const u8 = (
        if (has_metadata) data[document_end..] else null
    );

    // the version is read before the rest, so a document from the future
    // is reported as such, not as a parse error
    const version = (
        std.math.cast(
            u32,
            (
                try tlb_reflect.root_field_varint(
                    DocType(Content),
                    document,
                    "schema_version",
                )
            ) orelse return error.InvalidData,
        )
        orelse return error.InvalidData
    );
    try check_readable_version(version);

    const content = switch (content_filter) {
        .all =>
            try parse_content(
                Content,
                false,
                allocator,
                scratch,
                document,
                maybe_metadata,
            ),
        .all_except_metadata =>
            try parse_content(
                Content,
                true,
                allocator,
                scratch,
                document,
                maybe_metadata,
            ),
    };
    errdefer reflect.free_json(Content, allocator, content);

    return .{
        .schema_version = versioning.CURRENT_SCHEMA_VERSION,
        .content = try reflect.deep_clone_with(
            Content,
            .move,
            allocator,
            content,
        ),
    };
}

// ----------------------------------------------------------------------------
// Codec interface (see adapter.zig)
// ----------------------------------------------------------------------------

/// TLB: timeline document.
pub const TimelineCodec = struct {
    /// Decode a TLB timeline from the remaining bytes, applying the content
    /// filter.
    pub fn read(
        allocator: Allocator,
        reader: *std.Io.Reader,
        options: format_m.ReadOptions,
    ) !format_m.Document(*Timeline)
    {
        const buffer = try reader.allocRemaining(allocator, .unlimited);
        defer allocator.free(buffer);
        return try read_document(
            *Timeline,
            allocator,
            buffer,
            options.content_filter,
        );
    }

    /// Encode a TLB timeline using the selected metadata representation.
    pub fn write(
        allocator: Allocator,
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

/// TLCB: collection document.
pub const CollectionCodec = struct {
    /// Decode a TLCB collection from the remaining bytes, applying the
    /// content filter.
    pub fn read(
        allocator: Allocator,
        reader: *std.Io.Reader,
        options: format_m.ReadOptions,
    ) !format_m.Document(*Collection)
    {
        const buffer = try reader.allocRemaining(allocator, .unlimited);
        defer allocator.free(buffer);
        return try read_document(
            *Collection,
            allocator,
            buffer,
            options.content_filter,
        );
    }

    /// Encode a TLCB collection using the selected metadata representation.
    pub fn write(
        allocator: Allocator,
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

const ascii = @import("ascii.zig");
const fixtures = @import("test_fixtures.zig");

const test_encode = fixtures.encode;

/// Test helper: decode `bytes` with a codec namespace.
fn test_decode(
    comptime Codec: type,
    allocator: Allocator,
    bytes: []const u8,
    content_filter: format_m.ReadOptions.ContentFilter,
) !fixtures.CodecContent(Codec)
{
    return try fixtures.decode_with(
        Codec,
        allocator,
        bytes,
        .{ .content_filter = content_filter },
    );
}

/// Malformed input may fail to decode, but allocation failures must fail the
/// test.
fn damaged_input_decodes(
    comptime Codec: type,
    allocator: Allocator,
    bytes: []const u8,
    content_filter: format_m.ReadOptions.ContentFilter,
) !bool
{
    const content = (
        test_decode(Codec, allocator, bytes, content_filter)
        catch |err| {
            if (err == error.OutOfMemory)
            {
                return err;
            }
            return false;
        }
    );
    content.deinit(allocator);
    allocator.destroy(content);
    return true;
}

/// Expect every `.tlb` in `dir_path` to read to the same timeline as the
/// `.tla` beside it (compared through their TLA text).
fn expect_fixtures_match_tla(
    dir_path: []const u8,
) !void
{
    const io = std.testing.io;
    var dir = (
        try std.Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true })
    );
    defer dir.close(io);

    var count: usize = 0;
    var iter = dir.iterate();
    while (try iter.next(io))
        |entry|
    {
        if (
            entry.kind != .file
            or !std.mem.endsWith(u8, entry.name, ".tlb")
        )
        {
            continue;
        }
        var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer arena.deinit();
        const allocator = arena.allocator();

        const base = entry.name[0..entry.name.len - ".tlb".len];
        const tla_name = (
            try std.fmt.allocPrint(allocator, "{s}.tla", .{base})
        );
        const tla = (
            try dir.readFileAlloc(io, tla_name, allocator, .unlimited)
        );
        const tlb_data = try dir.readFileAlloc(
            io,
            entry.name,
            allocator,
            .unlimited,
        );

        var reader: std.Io.Reader = .fixed(tla);
        const from_tla = (
            try ascii.TimelineCodec.read(allocator, &reader, .{})
        ).content;
        const from_tlb = try test_decode(
            TimelineCodec,
            allocator,
            tlb_data,
            .all,
        );
        std.testing.expectEqualStrings(
            try test_encode(
                ascii.TimelineCodec,
                allocator,
                from_tla,
                .hash_reference,
            ),
            try test_encode(
                ascii.TimelineCodec,
                allocator,
                from_tlb,
                .hash_reference,
            ),
        )
        catch |err| {
            std.debug.print("(fixture: {s}/{s})\n", .{ dir_path, entry.name });
            return err;
        };
        count += 1;
    }
    try std.testing.expect(count > 0);
}

test "header: write and read round-trip"
{
    var buffer: [TLB_HEADER_SIZE]u8 = undefined;
    var stream: std.Io.Writer = .fixed(&buffer);
    const test_offset: u64 = 12345;
    try write_header(&stream, TLB_MAGIC, test_offset);
    const header = try read_header(&buffer, TLB_MAGIC);
    try std.testing.expectEqual(TLB_FORMAT_VERSION, header.version);
    try std.testing.expectEqual(test_offset, header.metadata_offset);
}

test "header: invalid magic number, short data and wrong kind"
{
    var bad_data: [TLB_HEADER_SIZE]u8 = @splat(0);
    @memcpy(bad_data[0..4], "BAD!");
    try std.testing.expectError(
        error.InvalidData,
        read_header(&bad_data, TLB_MAGIC),
    );
    try std.testing.expectError(
        error.InvalidData,
        read_header(bad_data[0..TLB_HEADER_SIZE - 1], TLB_MAGIC),
    );

    // a timeline header is not a collection header
    var buffer: [TLB_HEADER_SIZE]u8 = undefined;
    var stream: std.Io.Writer = .fixed(&buffer);
    try write_header(&stream, TLB_MAGIC, 0);
    try std.testing.expectError(
        error.InvalidData,
        read_header(&buffer, TLCB_MAGIC),
    );
}

test "header: FlatBuffers files (format version 1) are rejected clearly"
{
    // a FlatBuffers timeline: the old magic number
    var timeline: [TLB_HEADER_SIZE]u8 = @splat(0);
    @memcpy(timeline[0..4], "OTFB");
    timeline[7] = 1;
    try std.testing.expectError(
        error.LegacyFlatBuffersFormat,
        read_header(&timeline, TLB_MAGIC),
    );

    // a FlatBuffers collection: the same magic number, format version 1
    var collection: [TLB_HEADER_SIZE]u8 = @splat(0);
    @memcpy(collection[0..4], "TLCB");
    collection[7] = 1;
    try std.testing.expectError(
        error.LegacyFlatBuffersFormat,
        read_header(&collection, TLCB_MAGIC),
    );

    // a newer format version, and version 0
    collection[7] = TLB_FORMAT_VERSION + 1;
    try std.testing.expectError(
        error.UnsupportedVersion,
        read_header(&collection, TLCB_MAGIC),
    );
    collection[7] = 0;
    try std.testing.expectError(
        error.UnsupportedVersion,
        read_header(&collection, TLCB_MAGIC),
    );
}

test "tlb: every type, field and variant round-trips losslessly"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    // compared through their TLA text, which shows every field
    const tl = try fixtures.coverage_timeline(allocator);
    const collection = try fixtures.coverage_collection(allocator);
    inline for (
        .{
            .{ TimelineCodec, ascii.TimelineCodec, tl },
            .{ CollectionCodec, ascii.CollectionCodec, collection },
        },
    ) |case|
    {
        inline for (.{ .hash_reference, .no_metadata, .inline_metadata })
            |mode|
        {
            const binary_data = try test_encode(
                case[0],
                allocator,
                case[2],
                mode,
            );
            const back = try test_decode(
                case[0],
                allocator,
                binary_data,
                .all,
            );
            try std.testing.expectEqualStrings(
                try test_encode(case[1], allocator, case[2], mode),
                try test_encode(case[1], allocator, back, mode),
            );
        }

        // without metadata, the read is the document minus its metadata
        const binary_data = try test_encode(
            case[0],
            allocator,
            case[2],
            .hash_reference,
        );
        const no_md = try test_decode(
            case[0],
            allocator,
            binary_data,
            .all_except_metadata,
        );
        try std.testing.expectEqualStrings(
            try test_encode(case[1], allocator, case[2], .no_metadata),
            try test_encode(case[1], allocator, no_md, .hash_reference),
        );
    }
}

test "tlb: writing is deterministic and re-writing a read is stable"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const tl = try fixtures.coverage_timeline(allocator);
    const first = try test_encode(
        TimelineCodec,
        allocator,
        tl,
        .hash_reference,
    );
    const second = try test_encode(
        TimelineCodec,
        allocator,
        tl,
        .hash_reference,
    );
    try std.testing.expectEqualSlices(u8, first, second);

    const back = try test_decode(TimelineCodec, allocator, first, .all);
    const again = try test_encode(
        TimelineCodec,
        allocator,
        back,
        .hash_reference,
    );
    try std.testing.expectEqualSlices(u8, first, again);
}

test "tlb: reading owns its memory and leaks nothing"
{
    const allocator = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();

    const tl_data = try test_encode(
        TimelineCodec,
        arena.allocator(),
        try fixtures.coverage_timeline(arena.allocator()),
        .hash_reference,
    );
    inline for (.{ .all, .all_except_metadata })
        |filter|
    {
        const tl = try test_decode(TimelineCodec, allocator, tl_data, filter);
        defer
        {
            tl.deinit(allocator);
            allocator.destroy(tl);
        }
        try std.testing.expectEqualStrings("coverage", tl.name);
    }

    const collection_data = try test_encode(
        CollectionCodec,
        arena.allocator(),
        try fixtures.coverage_collection(arena.allocator()),
        .hash_reference,
    );
    const collection = try test_decode(
        CollectionCodec,
        allocator,
        collection_data,
        .all,
    );
    defer
    {
        collection.deinit(allocator);
        allocator.destroy(collection);
    }
    try std.testing.expectEqual(7, collection.children.len);
}

test "tlb: metadata is a separate segment after the timeline"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const tl = try fixtures.coverage_timeline(allocator);
    const data = try test_encode(
        TimelineCodec,
        allocator,
        tl,
        .hash_reference,
    );
    const header = try read_header(data, TLB_MAGIC);
    try std.testing.expect(header.metadata_offset > TLB_HEADER_SIZE);
    try std.testing.expect(header.metadata_offset < data.len);

    // the document segment alone is a complete document (clips refer to
    // metadata by hash, which is only resolved against the map)
    const document = data[TLB_HEADER_SIZE..@intCast(header.metadata_offset)];
    var rules: views.ReadRulesFor(true, u64) = .{
        .resolver = .{ .allocator = allocator, .scratch = allocator },
    };
    const parsed = try tlb_reflect.parse_with(
        TimelineDoc,
        allocator,
        document,
        &rules,
    );
    try std.testing.expectEqualStrings("coverage", parsed.name);
    try std.testing.expectEqual(
        versioning.CURRENT_SCHEMA_VERSION,
        parsed.schema_version,
    );

    // no metadata: no segment
    const no_md = try test_encode(TimelineCodec, allocator, tl, .no_metadata);
    try std.testing.expectEqual(
        0,
        (try read_header(no_md, TLB_MAGIC)).metadata_offset,
    );
    try std.testing.expect(no_md.len < data.len);
}

test "tlb: skipping metadata never reads the metadata segment"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const tl = try fixtures.coverage_timeline(allocator);
    const data = try test_encode(
        TimelineCodec,
        allocator,
        tl,
        .hash_reference,
    );
    const offset: usize = @intCast(
        (try read_header(data, TLB_MAGIC)).metadata_offset,
    );

    // wreck the metadata segment
    const wrecked = try allocator.dupe(u8, data);
    @memset(wrecked[offset..], 0xff);

    const tl_no_md = try test_decode(
        TimelineCodec,
        std.testing.allocator,
        wrecked,
        .all_except_metadata,
    );
    defer
    {
        tl_no_md.deinit(std.testing.allocator);
        std.testing.allocator.destroy(tl_no_md);
    }
    try std.testing.expectEqualStrings("coverage", tl_no_md.name);

    try std.testing.expect(
        std.meta.isError(
            test_decode(
                TimelineCodec,
                std.testing.allocator,
                wrecked,
                .all,
            ),
        ),
    );
}

test "tlb: deeply nested compositions round-trip"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    // 60 stacks in stacks: well past a handful, and about 180 of the
    // reader's nesting levels (see `tlb_wire.MAX_DEPTH`)
    var current = try allocator.create(Stack);
    current.* = .empty;
    for (0..60)
        |_|
    {
        const children = try allocator.alloc(Handle, 1);
        children[0] = .{ .stack = current };
        const parent = try allocator.create(Stack);
        parent.* = .{ .children = children };
        current = parent;
    }
    const tl = try allocator.create(Timeline);
    tl.* = .{ .name = "nested", .tracks = current.* };

    const data = try test_encode(TimelineCodec, allocator, tl, .no_metadata);
    const back = try test_decode(TimelineCodec, allocator, data, .all);
    try std.testing.expectEqualStrings(
        try test_encode(ascii.TimelineCodec, allocator, tl, .no_metadata),
        try test_encode(ascii.TimelineCodec, allocator, back, .no_metadata),
    );
}

test "tlb: unreadable schema versions are rejected"
{
    try check_readable_version(versioning.CURRENT_SCHEMA_VERSION);
    try std.testing.expectError(
        error.SchemaVersionNewerThanSupported,
        check_readable_version(versioning.CURRENT_SCHEMA_VERSION + 1),
    );
    try std.testing.expectError(
        error.UpgradeNotSupported,
        check_readable_version(OLDEST_READABLE_SCHEMA_VERSION - 1),
    );
}

test "tlb: a newer schema version is reported before the rest is parsed"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    // a document of the future: the version, then fields this reader does
    // not know (and whose layout it could not parse)
    var out: std.Io.Writer.Allocating = .init(allocator);
    try write_header(&out.writer, TLB_MAGIC, 0);
    const Future = struct {
        schema_version: u32,
        name: []const u8 = "",
        tracks: []const u8 = "",
    };
    try tlb_reflect.write_with(
        &out,
        Future{
            .schema_version = versioning.CURRENT_SCHEMA_VERSION + 1,
            .name = "future",
            .tracks = "not a stack",
        },
        tlb_reflect.NoRules{},
    );
    try std.testing.expectError(
        error.SchemaVersionNewerThanSupported,
        test_decode(TimelineCodec, allocator, out.written(), .all),
    );
}

test "tlb: hostile and damaged files fail cleanly"
{
    const TestInfo = struct {
        fn init(
            comptime Codec: type,
        ) type
        {
            return struct {
                const codec = Codec;
                fixture: fn (
                    Allocator,
                ) anyerror!fixtures.CodecContent(Codec),
                metadata_mode: format_m.WriteOptions.MetadataMode = (
                    .hash_reference
                ),
                content_filter: format_m.ReadOptions.ContentFilter = .all,
            };
        }
    };

    // This exhaustive sweep repeats the same allocation paths thousands of
    // times. Keep the safety and leak checks without capturing each stack.
    var checked = std.heap.SafeAllocator.init(
        std.heap.smp_allocator,
        .{
            .stack_trace_frames = 0,
        },
    );
    defer if (checked.deinit() != 0)
    {
        @panic("decode leaked");
    };
    const allocator = checked.allocator();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();

    const cases = .{
        TestInfo.init(TimelineCodec){ .fixture = fixtures.coverage_timeline },
        // Avoid repeating coverage_timeline's entire track inside the
        // collection (which inflates the sweep 3x); keep every collection,
        // nested timeline, handle kind (including nested collection), and
        // JSON value kind populated.
        TestInfo.init(CollectionCodec){
            .fixture = fixtures.damage_collection,
        },
        TestInfo.init(CollectionCodec){
            .fixture = fixtures.damage_collection,
            .metadata_mode = .inline_metadata,
        },
        TestInfo.init(CollectionCodec){
            .fixture = fixtures.damage_collection,
            .metadata_mode = .inline_metadata,
            .content_filter = .all_except_metadata,
        },
        TestInfo.init(CollectionCodec){
            .fixture = fixtures.damage_collection,
            .content_filter = .all_except_metadata,
        },
    };

    inline for (cases)
        |info|
    {
        const Codec = @TypeOf(info).codec;
        const data = try test_encode(
            Codec,
            arena.allocator(),
            try info.fixture(arena.allocator()),
            info.metadata_mode,
        );

        const header = try read_header(
            data,
            magic_of(fixtures.CodecContent(Codec)),
        );
        // every truncation before the skipped metadata segment is an error;
        // with `.all_except_metadata`, truncating inside the skipped segment
        // leaves the header and document intact and may succeed cleanly.
        for (0..data.len)
            |len|
        {
            const must_fail = (
                info.content_filter == .all
                or header.metadata_offset == 0
                or len <= header.metadata_offset
            );
            const decoded = try damaged_input_decodes(
                Codec,
                allocator,
                data[0..len],
                info.content_filter,
            );
            try std.testing.expect(
                (
                    !must_fail
                    or !decoded
                ),
            );
        }

        // single byte damage: a clean error or a (different) document,
        // never a crash or a leak
        const copy = try arena.allocator().dupe(u8, data);
        for (0..copy.len)
            |index|
        {
            for ([_]u8{ 0x01, 0x80, 0xff })
                |mask|
            {
                copy[index] = data[index] ^ mask;
                _ = try damaged_input_decodes(
                    Codec,
                    allocator,
                    copy,
                    info.content_filter,
                );
            }
            copy[index] = data[index];
        }
    }
}

test "tlb: fixtures read the same as their tla"
{
    try expect_fixtures_match_tla("test_files");
    try expect_fixtures_match_tla("otio_sample_data");
    if (build_options.include_production_tests)
    {
        try expect_fixtures_match_tla("production_test_files");
    }
}

test "tlb: a document failing after its metadata was handed out leaks nothing"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    // the same structure, but a metadata segment without the markers'
    // metadata: clips take their entries, then a marker's key is missing
    const tl = try fixtures.coverage_timeline(allocator);
    const data = try test_encode(
        TimelineCodec,
        allocator,
        tl,
        .hash_reference,
    );
    tl.markers[0].maybe_metadata_json = null;
    const other = try test_encode(
        TimelineCodec,
        allocator,
        tl,
        .hash_reference,
    );

    const offset: usize = @intCast(
        (try read_header(data, TLB_MAGIC)).metadata_offset,
    );
    const other_offset: usize = @intCast(
        (try read_header(other, TLB_MAGIC)).metadata_offset,
    );
    const spliced = try std.mem.concat(
        allocator,
        u8,
        &.{ data[0..offset], other[other_offset..] },
    );
    try std.testing.expectError(
        error.UnknownMetadataHash,
        test_decode(TimelineCodec, std.testing.allocator, spliced, .all),
    );
}

test "tlb: the binary layout of every type is frozen (append-only)"
{
    // Struct fields are identified by their position in the declaration, and
    // enum and union tags by their position too: reordering, removing or
    // inserting one in the middle silently breaks every existing file.  If
    // this fails because a field was appended at the END of its struct (or a
    // tag at the end of its enum or union), update the golden file (see
    // below); anything else needs a format version bump.
    //
    // To update: replace tlb_layout.golden.txt with
    // `tlb_reflect.layout(TimelineDoc, views.WriteRulesFor(u64))` followed by
    // `tlb_reflect.layout(CollectionDoc, views.WriteRulesFor(u64))`.
    const text = comptime (
        tlb_reflect.layout(TimelineDoc, views.WriteRulesFor(u64))
        ++ tlb_reflect.layout(CollectionDoc, views.WriteRulesFor(u64))
    );
    try std.testing.expectEqualStrings(
        @embedFile("tlb_layout.golden.txt"),
        text,
    );
}
