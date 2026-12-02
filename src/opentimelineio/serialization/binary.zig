//! Binary serialization for OTIO schema types using FlatBuffers format.
//!
//! The TLB tables (tlb_schema/tlb.fbs) mirror the schema types; metadata
//! is stored once per content hash in the document's metadata map (see
//! metadata_map.zig), in a separate segment for timelines.
//!
//! File format (version 1):
//!   Bytes 0-3:   Magic number "OTFB" (0x4F544642)
//!   Bytes 4-7:   Format version (u32 big-endian) - version 1
//!   Bytes 8-15:  Metadata offset (u64 big-endian) - byte offset where metadata starts
//!                Set to 0 if no metadata, or file size if metadata at end
//!   Bytes 16+:   FlatBuffers data
//!
//! The metadata offset allows readers to skip parsing metadata by truncating
//! the data at that position. This provides significant performance gains
//! for large files with extensive metadata (e.g., AAF imports).
//!
//! Codec interface (see adapter.zig):
//!   `TimelineCodec.read` / `.write`   - .tlb
//!   `CollectionCodec.read` / `.write` - .tlcb

const std = @import("std");
const build_options = @import("build_options");

const flatbuffers = @import("flatbuffers");

const tlb = @import("tlb_schema").tlb;

const opentime = @import("opentime");
const sampling = @import("sampling");
const curve = @import("curve");
const topology_m = @import("topology");

const schema = @import("../schema.zig");

// local
const versioning = @import("versioning.zig");
const format_m = @import("format.zig");
const bounds_m = @import("bounds.zig");
const reflect = @import("reflect.zig");
const doc_metadata = @import("metadata_map.zig");
const json_metadata = @import("../json_metadata.zig");

const Handle = schema.references.CompositionItemHandle;

/// Metadata as stored: a map of keys to values.
const MetadataValue = std.json.Value;
const MetadataMap = std.json.ObjectMap;

const Allocator = std.mem.Allocator;

/// Conditionally print test output based on build option
fn test_print(
    comptime fmt: []const u8,
    args: anytype,
) void
{
    if (build_options.test_output)
    {
        std.debug.print(fmt, args);
    }
}

/// Lap timer for optional performance timing (returns elapsed ms since last
/// call).
fn lap(
    last_ts: *u64,
) f64
{
    const now = std.c.mach_absolute_time();
    const elapsed = now - last_ts.*;
    last_ts.* = now;
    return @as(f64, @floatFromInt(elapsed)) / 1_000_000.0;
}

// ----------------------------------------------------------------------------
// File Format Constants
// ----------------------------------------------------------------------------

pub const TLB_MAGIC: [4]u8 = .{ 'O', 'T', 'F', 'B' };
pub const TLB_FORMAT_VERSION: u32 = 1;
pub const TLB_HEADER_SIZE: usize = 16;

/// Oldest schema version a TLB/TLCB buffer can have and still be read by
/// this (current) reader.
///
/// TLB relies on FlatBuffers schema evolution: a schema version change that
/// only adds optional fields (or deprecates old ones) in `tlb.fbs` keeps
/// older buffers readable, so this stays put.  A change that is not
/// FlatBuffers-compatible must copy the old generated reader to
/// `tlb_schema/tlb_vN.zig`, convert older buffers with it, and raise this.
/// Older versions cannot be written as TLB.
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

// Magic(4) + Version(4) + MetadataOffset(8)
// ----------------------------------------------------------------------------
// Header Functions
// ----------------------------------------------------------------------------

fn write_header(
    writer: anytype,
    metadata_offset: u64,
) !void
{
    try writer.writeAll(&TLB_MAGIC);
    // Version (u32 big-endian)
    try writer.writeByte(@intCast((TLB_FORMAT_VERSION >> 24) & 0xFF));
    try writer.writeByte(@intCast((TLB_FORMAT_VERSION >> 16) & 0xFF));
    try writer.writeByte(@intCast((TLB_FORMAT_VERSION >> 8) & 0xFF));
    try writer.writeByte(@intCast(TLB_FORMAT_VERSION & 0xFF));
    // Metadata offset (u64 big-endian)
    try writer.writeByte(@intCast((metadata_offset >> 56) & 0xFF));
    try writer.writeByte(@intCast((metadata_offset >> 48) & 0xFF));
    try writer.writeByte(@intCast((metadata_offset >> 40) & 0xFF));
    try writer.writeByte(@intCast((metadata_offset >> 32) & 0xFF));
    try writer.writeByte(@intCast((metadata_offset >> 24) & 0xFF));
    try writer.writeByte(@intCast((metadata_offset >> 16) & 0xFF));
    try writer.writeByte(@intCast((metadata_offset >> 8) & 0xFF));
    try writer.writeByte(@intCast(metadata_offset & 0xFF));
}

pub const HeaderInfo = struct {
    version: u32,
    metadata_offset: u64,
};

fn read_header(
    data: []const u8,
) !HeaderInfo
{
    if (data.len < TLB_HEADER_SIZE)
    {
        return error.InvalidData;
    }
    if (!std.mem.eql(u8, data[0..4], &TLB_MAGIC))
    {
        return error.InvalidData;
    }

    const version: u32 = (
        (@as(u32, data[4]) << 24)
        | (@as(u32, data[5]) << 16)
        | (@as(u32, data[6]) << 8)
        | @as(u32, data[7])
    );

    if (version > TLB_FORMAT_VERSION)
    {
        return error.UnsupportedVersion;
    }

    // Read metadata offset (u64 big-endian)
    const metadata_offset: u64 = (
        (@as(u64, data[8]) << 56)
        | (@as(u64, data[9]) << 48)
        | (@as(u64, data[10]) << 40)
        | (@as(u64, data[11]) << 32)
        | (@as(u64, data[12]) << 24)
        | (@as(u64, data[13]) << 16)
        | (@as(u64, data[14]) << 8)
        | @as(u64, data[15])
    );

    return .{ .version = version, .metadata_offset = metadata_offset };
}

// ----------------------------------------------------------------------------
// Metadata Conversion: MetadataMap -> FlatBuffers (High-Performance Columnar
// Format)
// ----------------------------------------------------------------------------
//
// The columnar format stores metadata in parallel arrays:
// - keys: [string] - all keys in one vector
// - types: [byte] - type of each value
// - scalars: [PackedScalar] - packed bool/int/float values (inline, no
// vtable!)
// - string_values/indices: strings stored separately with index mapping
// - nested_blocks/indices: nested objects stored as sub-blocks
//
// This reduces tables from O(n) to O(1) for flat metadata objects!

/// Convert a KV metadata value to a columnar MetadataBlock
/// This is the high-performance path that batches all entries into vectors
fn metadata_kv_to_block(
    builder: *flatbuffers.Builder,
    allocator: Allocator,
    kv: MetadataMap,
) anyerror!tlb.MetadataBlock
{
    const count = kv.count();
    if (count == 0)
    {
        return try builder.writeTable(tlb.MetadataBlock, .{});
    }

    // Pre-allocate all arrays
    const keys = try allocator.alloc([]const u8, count);
    const types = try allocator.alloc(tlb.MetadataType, count);
    const scalars = try allocator.alloc(tlb.PackedScalar, count);

    // Track string, nested, and array values separately
    var string_values_list: std.ArrayList([]const u8) = .empty;
    var string_indices_list: std.ArrayList(u32) = .empty;
    var nested_blocks_list: std.ArrayList(tlb.MetadataBlock) = .empty;
    var nested_indices_list: std.ArrayList(u32) = .empty;
    var array_blocks_list: std.ArrayList(tlb.MetadataBlock) = .empty;
    var array_indices_list: std.ArrayList(u32) = .empty;

    var i: usize = 0;
    for (kv.keys(), kv.values())
        |key, value|
    {
        keys[i] = key;

        switch (value) {
            .null => {
                types[i] = .Null;
                scalars[i] = .{
                    .bool_val = false,
                    .int_val = 0,
                    .float_val = 0.0,
                };
            },
            .bool => |b| {
                types[i] = .Bool;
                scalars[i] = .{
                    .bool_val = b,
                    .int_val = 0,
                    .float_val = 0.0,
                };
            },
            .integer => |v| {
                types[i] = .Int;
                scalars[i] = .{
                    .bool_val = false,
                    .int_val = v,
                    .float_val = 0.0,
                };
            },
            .float => |f| {
                types[i] = .Float;
                scalars[i] = .{
                    .bool_val = false,
                    .int_val = 0,
                    .float_val = f,
                };
            },
            .string => |s| {
                types[i] = .String;
                scalars[i] = .{
                    .bool_val = false,
                    .int_val = 0,
                    .float_val = 0.0,
                };
                try string_indices_list.append(allocator, @intCast(i));
                try string_values_list.append(allocator, s);
            },
            .number_string => return error.InvalidMetadataValue,
            .object => |nested_kv| {
                types[i] = .KV;
                scalars[i] = .{
                    .bool_val = false,
                    .int_val = 0,
                    .float_val = 0.0,
                };
                try nested_indices_list.append(allocator, @intCast(i));
                const nested_block = try metadata_kv_to_block(
                    builder,
                    allocator,
                    nested_kv,
                );
                try nested_blocks_list.append(allocator, nested_block);
            },
            .array => |arr| {
                types[i] = .Array;
                scalars[i] = .{
                    .bool_val = false,
                    .int_val = 0,
                    .float_val = 0.0,
                };
                try array_indices_list.append(allocator, @intCast(i));
                const array_block = try metadata_array_to_block(
                    builder,
                    allocator,
                    arr.items,
                );
                try array_blocks_list.append(allocator, array_block);
            },
        }
        i += 1;
    }

    return try builder.writeTable(
        tlb.MetadataBlock,
        .{
            .keys = keys,
            .types = types,
            .scalars = scalars,
            .string_values = if (string_values_list.items.len > 0) (
                string_values_list.items
            )
            else null,
            .string_indices = if (string_indices_list.items.len > 0) (
                string_indices_list.items
            )
            else null,
            .nested_blocks = if (nested_blocks_list.items.len > 0) (
                nested_blocks_list.items
            )
            else null,
            .nested_indices = if (nested_indices_list.items.len > 0) (
                nested_indices_list.items
            )
            else null,
            .array_blocks = if (array_blocks_list.items.len > 0) (
                array_blocks_list.items
            )
            else null,
            .array_indices = if (array_indices_list.items.len > 0) (
                array_indices_list.items
            )
            else null,
        },
    );
}

/// Convert an array of MetadataValues to a columnar MetadataBlock
/// Array elements are stored with empty keys (position is implicit)
fn metadata_array_to_block(
    builder: *flatbuffers.Builder,
    allocator: Allocator,
    arr: []const MetadataValue,
) anyerror!tlb.MetadataBlock
{
    const count = arr.len;
    if (count == 0)
    {
        return try builder.writeTable(tlb.MetadataBlock, .{});
    }

    // Pre-allocate all arrays
    const keys = try allocator.alloc([]const u8, count);
    const types = try allocator.alloc(tlb.MetadataType, count);
    const scalars = try allocator.alloc(tlb.PackedScalar, count);

    // Track string, nested, and array values separately
    var string_values_list: std.ArrayList([]const u8) = .empty;
    var string_indices_list: std.ArrayList(u32) = .empty;
    var nested_blocks_list: std.ArrayList(tlb.MetadataBlock) = .empty;
    var nested_indices_list: std.ArrayList(u32) = .empty;
    var array_blocks_list: std.ArrayList(tlb.MetadataBlock) = .empty;
    var array_indices_list: std.ArrayList(u32) = .empty;

    for (arr, 0..)
        |value, i|
    {
        keys[i] = ""; // Empty key for array elements
        switch (value) {
            .null => {
                types[i] = .Null;
                scalars[i] = .{
                    .bool_val = false,
                    .int_val = 0,
                    .float_val = 0.0,
                };
            },
            .bool => |b| {
                types[i] = .Bool;
                scalars[i] = .{
                    .bool_val = b,
                    .int_val = 0,
                    .float_val = 0.0,
                };
            },
            .integer => |v| {
                types[i] = .Int;
                scalars[i] = .{
                    .bool_val = false,
                    .int_val = v,
                    .float_val = 0.0,
                };
            },
            .float => |f| {
                types[i] = .Float;
                scalars[i] = .{
                    .bool_val = false,
                    .int_val = 0,
                    .float_val = f,
                };
            },
            .string => |s| {
                types[i] = .String;
                scalars[i] = .{
                    .bool_val = false,
                    .int_val = 0,
                    .float_val = 0.0,
                };
                try string_indices_list.append(allocator, @intCast(i));
                try string_values_list.append(allocator, s);
            },
            .number_string => return error.InvalidMetadataValue,
            .object => |nested_kv| {
                types[i] = .KV;
                scalars[i] = .{
                    .bool_val = false,
                    .int_val = 0,
                    .float_val = 0.0,
                };
                try nested_indices_list.append(allocator, @intCast(i));
                const nested_block = try metadata_kv_to_block(
                    builder,
                    allocator,
                    nested_kv,
                );
                try nested_blocks_list.append(allocator, nested_block);
            },
            .array => |nested_arr| {
                types[i] = .Array;
                scalars[i] = .{
                    .bool_val = false,
                    .int_val = 0,
                    .float_val = 0.0,
                };
                try array_indices_list.append(allocator, @intCast(i));
                const array_block = try metadata_array_to_block(
                    builder,
                    allocator,
                    nested_arr.items,
                );
                try array_blocks_list.append(allocator, array_block);
            },
        }
    }

    return try builder.writeTable(
        tlb.MetadataBlock,
        .{
            .keys = keys,
            .types = types,
            .scalars = scalars,
            .string_values = if (string_values_list.items.len > 0) (
                string_values_list.items
            )
            else null,
            .string_indices = if (string_indices_list.items.len > 0) (
                string_indices_list.items
            )
            else null,
            .nested_blocks = if (nested_blocks_list.items.len > 0) (
                nested_blocks_list.items
            )
            else null,
            .nested_indices = if (nested_indices_list.items.len > 0) (
                nested_indices_list.items
            )
            else null,
            .array_blocks = if (array_blocks_list.items.len > 0) (
                array_blocks_list.items
            )
            else null,
            .array_indices = if (array_indices_list.items.len > 0) (
                array_indices_list.items
            )
            else null,
        },
    );
}

/// Convert a MetadataMap to single-table columnar format (MetadataMap)
/// This format eliminates vtable overhead by storing all metadata in one
/// table
/// with parallel arrays, instead of one table per hash entry.
fn metadata_map_to_fb(
    builder: *flatbuffers.Builder,
    allocator: Allocator,
    unwrapped_map: MetadataMap,
) !?tlb.MetadataMap
{
    const hash_count = unwrapped_map.count();
    if (hash_count == 0)
    {
        return null;
    }

    // values that are not objects are stored as `{ "": value }` (see
    // `wrapped_indices` in tlb.fbs)
    var metadata_map = unwrapped_map;
    var wrapped_indices: std.ArrayList(u32) = .empty;
    for (unwrapped_map.values(), 0..)
        |value, i|
    {
        if (value == .object)
        {
            continue;
        }
        if (wrapped_indices.items.len == 0)
        {
            metadata_map = try unwrapped_map.clone(allocator);
        }
        var wrapper: MetadataMap = .empty;
        try wrapper.put(allocator, "", value);
        metadata_map.values()[i] = .{ .object = wrapper };
        try wrapped_indices.append(allocator, @intCast(i));
    }

    // First pass: count total entries across all hashes
    var total_entries: usize = 0;
    for (metadata_map.values())
        |value|
    {
        switch (value) {
            .object => |kv| total_entries += kv.count(),
            else => {},
        }
    }

    // Allocate all parallel arrays
    const hashes = try allocator.alloc([]const u8, hash_count);
    const block_offsets = try allocator.alloc(u32, hash_count);
    const block_lengths = try allocator.alloc(u32, hash_count);

    const all_keys = try allocator.alloc([]const u8, total_entries);
    const all_types = try allocator.alloc(u8, total_entries);
    const all_scalars = try allocator.alloc(tlb.PackedScalar, total_entries);

    // Track string and nested values
    var string_values_list: std.ArrayList([]const u8) = .empty;
    var string_key_indices_list: std.ArrayList(u32) = .empty;
    var string_value_indices_list: std.ArrayList(u32) = .empty;
    var nested_blocks_list: std.ArrayList(tlb.MetadataBlock) = .empty;
    var nested_key_indices_list: std.ArrayList(u32) = .empty;
    var nested_block_indices_list: std.ArrayList(u32) = .empty;

    // Fill the arrays
    var hash_idx: usize = 0;
    var flat_idx: usize = 0;

    for (metadata_map.keys(), metadata_map.values())
        |hash, value|
    {
        hashes[hash_idx] = hash;
        block_offsets[hash_idx] = @intCast(flat_idx);

        const entry_count: usize = switch (value) {
            .object => |kv| blk: {
                const count = kv.count();

                for (kv.keys(), kv.values())
                    |key, val|
                {
                    all_keys[flat_idx] = key;

                    switch (val) {
                        .null => {
                            all_types[flat_idx] = @intFromEnum(
                                tlb.MetadataType.Null,
                            );
                            all_scalars[flat_idx] = .{
                                .bool_val = false,
                                .int_val = 0,
                                .float_val = 0.0,
                            };
                        },
                        .bool => |b| {
                            all_types[flat_idx] = @intFromEnum(
                                tlb.MetadataType.Bool,
                            );
                            all_scalars[flat_idx] = .{
                                .bool_val = b,
                                .int_val = 0,
                                .float_val = 0.0,
                            };
                        },
                        .integer => |v| {
                            all_types[flat_idx] = @intFromEnum(
                                tlb.MetadataType.Int,
                            );
                            all_scalars[flat_idx] = .{
                                .bool_val = false,
                                .int_val = v,
                                .float_val = 0.0,
                            };
                        },
                        .float => |f| {
                            all_types[flat_idx] = @intFromEnum(
                                tlb.MetadataType.Float,
                            );
                            all_scalars[flat_idx] = .{
                                .bool_val = false,
                                .int_val = 0,
                                .float_val = f,
                            };
                        },
                        .string => |s| {
                            all_types[flat_idx] = @intFromEnum(
                                tlb.MetadataType.String,
                            );
                            all_scalars[flat_idx] = .{
                                .bool_val = false,
                                .int_val = 0,
                                .float_val = 0.0,
                            };
                            try string_key_indices_list.append(
                                allocator,
                                @intCast(flat_idx),
                            );
                            try string_value_indices_list.append(
                                allocator,
                                @intCast(string_values_list.items.len),
                            );
                            try string_values_list.append(allocator, s);
                        },
                        .number_string => return error.InvalidMetadataValue,
                        .object => |nested_kv| {
                            all_types[flat_idx] = @intFromEnum(
                                tlb.MetadataType.KV,
                            );
                            all_scalars[flat_idx] = .{
                                .bool_val = false,
                                .int_val = 0,
                                .float_val = 0.0,
                            };
                            try nested_key_indices_list.append(
                                allocator,
                                @intCast(flat_idx),
                            );
                            try nested_block_indices_list.append(
                                allocator,
                                @intCast(nested_blocks_list.items.len),
                            );
                            const nested_block = try metadata_kv_to_block(
                                builder,
                                allocator,
                                nested_kv,
                            );
                            try nested_blocks_list.append(
                                allocator,
                                nested_block,
                            );
                        },
                        .array => |arr| {
                            all_types[flat_idx] = @intFromEnum(
                                tlb.MetadataType.Array,
                            );
                            all_scalars[flat_idx] = .{
                                .bool_val = false,
                                .int_val = 0,
                                .float_val = 0.0,
                            };
                            // Store array as MetadataBlock using
                            // nested_blocks mechanism
                            try nested_key_indices_list.append(
                                allocator,
                                @intCast(flat_idx),
                            );
                            try nested_block_indices_list.append(
                                allocator,
                                @intCast(nested_blocks_list.items.len),
                            );
                            const array_block = try metadata_array_to_block(
                                builder,
                                allocator,
                                arr.items,
                            );
                            try nested_blocks_list.append(
                                allocator,
                                array_block,
                            );
                        },
                    }
                    flat_idx += 1;
                }
                break :blk count;
            },
            else => 0,
        };

        block_lengths[hash_idx] = @intCast(entry_count);
        hash_idx += 1;
    }

    return try builder.writeTable(
        tlb.MetadataMap,
        .{
            .wrapped_indices = (
                if (wrapped_indices.items.len > 0) wrapped_indices.items
                else null
            ),
            .hashes = hashes,
            .block_offsets = block_offsets,
            .block_lengths = block_lengths,
            .all_keys = all_keys,
            .all_types = all_types,
            .all_scalars = all_scalars,
            .string_values = if (string_values_list.items.len > 0) (
                string_values_list.items
            )
            else null,
            .string_key_indices = if (string_key_indices_list.items.len > 0) (
                string_key_indices_list.items
            )
            else null,
            .string_value_indices = if (string_value_indices_list.items.len
            > 0) string_value_indices_list.items
            else null,
            .nested_blocks = if (nested_blocks_list.items.len > 0) (
                nested_blocks_list.items
            )
            else null,
            .nested_key_indices = if (nested_key_indices_list.items.len > 0) (
                nested_key_indices_list.items
            )
            else null,
            .nested_block_indices = if (nested_block_indices_list.items.len
            > 0) nested_block_indices_list.items
            else null,
        },
    );
}

// ----------------------------------------------------------------------------
// Metadata Conversion: FlatBuffers -> MetadataMap (High-Performance Columnar
// Format)
// ----------------------------------------------------------------------------

/// Error type for metadata block conversion
const MetadataBlockConvertError = error{OutOfMemory};

/// Convert a MetadataBlock representing an array back to a metadata array
fn fb_block_to_metadata_array(
    allocator: Allocator,
    block: tlb.MetadataBlock,
) MetadataBlockConvertError!std.json.Array
{
    const keys_vec = block.keys() orelse return .init(allocator);
    const types_vec = block.types() orelse return .init(allocator);
    const scalars_vec = block.scalars() orelse return .init(allocator);

    const count = keys_vec.len();
    if (count == 0)
    {
        return .init(allocator);
    }

    var result = try allocator.alloc(MetadataValue, count);
    var filled: usize = 0;
    errdefer
    {
        for (result[0..filled])
            |value|
        {
            json_metadata.deinit(allocator, value);
        }
        allocator.free(result);
    }

    // Build lookup tables for strings, nested blocks, and arrays
    var string_lookup = std.AutoHashMap(u32, u32).init(allocator);
    defer string_lookup.deinit();
    var nested_lookup = std.AutoHashMap(u32, u32).init(allocator);
    defer nested_lookup.deinit();
    var array_lookup = std.AutoHashMap(u32, u32).init(allocator);
    defer array_lookup.deinit();

    if (block.string_indices())
        |si|
    {
        for (0..si.len())
            |j|
        {
            try string_lookup.put(si.get(j), @intCast(j));
        }
    }
    if (block.nested_indices())
        |ni|
    {
        for (0..ni.len())
            |j|
        {
            try nested_lookup.put(ni.get(j), @intCast(j));
        }
    }
    if (block.array_indices())
        |ai|
    {
        for (0..ai.len())
            |j|
        {
            try array_lookup.put(ai.get(j), @intCast(j));
        }
    }

    for (0..count)
        |i|
    {
        const value_type: tlb.MetadataType = types_vec.get(i);
        const scalar = scalars_vec.get(i);

        result[i] = switch (value_type) {
            .Null => .null,
            .Bool => .{ .bool = scalar.bool_val },
            .Int => .{ .integer = scalar.int_val },
            .Float => .{ .float = scalar.float_val },
            .String => blk: {
                if (string_lookup.get(@intCast(i)))
                    |str_list_idx|
                {
                    if (block.string_values())
                        |sv|
                    {
                        if (str_list_idx < sv.len())
                        {
                            break :blk .{
                                .string = try allocator.dupe(
                                    u8,
                                    sv.get(str_list_idx),
                                ),
                            };
                        }
                    }
                }
                break :blk .{ .string = "" };
            },
            .KV => blk: {
                if (nested_lookup.get(@intCast(i)))
                    |blk_list_idx|
                {
                    if (block.nested_blocks())
                        |nb|
                    {
                        if (blk_list_idx < nb.len())
                        {
                            break :blk .{
                                .object = try fb_block_to_metadata_kv(
                                    allocator,
                                    nb.get(blk_list_idx),
                                ),
                            };
                        }
                    }
                }
                break :blk .{ .object = .empty };
            },
            .Array => blk: {
                if (array_lookup.get(@intCast(i)))
                    |arr_list_idx|
                {
                    if (block.array_blocks())
                        |ab|
                    {
                        if (arr_list_idx < ab.len())
                        {
                            break :blk .{
                                .array = try fb_block_to_metadata_array(
                                    allocator,
                                    ab.get(arr_list_idx),
                                ),
                            };
                        }
                    }
                }
                break :blk .{ .array = .init(allocator) };
            },
        };
        filled = i + 1;
    }

    return .fromOwnedSlice(allocator, result);
}

/// Convert a columnar MetadataBlock back to a MetadataMap
fn fb_block_to_metadata_kv(
    allocator: Allocator,
    block: tlb.MetadataBlock,
) MetadataBlockConvertError!MetadataMap
{
    const keys_vec = block.keys() orelse return .empty;
    const types_vec = (
        block.types()
        orelse return .empty
    );
    const scalars_vec = block.scalars() orelse return .empty;

    const count = keys_vec.len();
    if (count == 0)
    {
        return .empty;
    }

    var map: MetadataMap = .empty;
    errdefer json_metadata.deinit(allocator, .{ .object = map });
    try map.ensureTotalCapacity(allocator, count);

    // Build lookup tables for strings, nested blocks, and arrays
    var string_lookup = std.AutoHashMap(u32, u32).init(allocator);
    defer string_lookup.deinit();
    var nested_lookup = std.AutoHashMap(u32, u32).init(allocator);
    defer nested_lookup.deinit();
    var array_lookup = std.AutoHashMap(u32, u32).init(allocator);
    defer array_lookup.deinit();

    if (block.string_indices())
        |si|
    {
        for (0..si.len())
            |j|
        {
            try string_lookup.put(si.get(j), @intCast(j));
        }
    }
    if (block.nested_indices())
        |ni|
    {
        for (0..ni.len())
            |j|
        {
            try nested_lookup.put(ni.get(j), @intCast(j));
        }
    }
    if (block.array_indices())
        |ai|
    {
        for (0..ai.len())
            |j|
        {
            try array_lookup.put(ai.get(j), @intCast(j));
        }
    }

    for (0..count)
        |i|
    {
        const key = try allocator.dupe(u8, keys_vec.get(i));
        errdefer allocator.free(key);
        const value_type: tlb.MetadataType = types_vec.get(i);
        const scalar = scalars_vec.get(i);

        const value: MetadataValue = switch (value_type) {
            .Null => .null,
            .Bool => .{ .bool = scalar.bool_val },
            .Int => .{ .integer = scalar.int_val },
            .Float => .{ .float = scalar.float_val },
            .String => blk: {
                if (string_lookup.get(@intCast(i)))
                    |str_list_idx|
                {
                    if (block.string_values())
                        |sv|
                    {
                        if (str_list_idx < sv.len())
                        {
                            break :blk .{
                                .string = try allocator.dupe(
                                    u8,
                                    sv.get(str_list_idx),
                                ),
                            };
                        }
                    }
                }
                break :blk .{ .string = "" };
            },
            .KV => blk: {
                if (nested_lookup.get(@intCast(i)))
                    |blk_list_idx|
                {
                    if (block.nested_blocks())
                        |nb|
                    {
                        if (blk_list_idx < nb.len())
                        {
                            break :blk .{
                                .object = try fb_block_to_metadata_kv(
                                    allocator,
                                    nb.get(blk_list_idx),
                                ),
                            };
                        }
                    }
                }
                break :blk .{ .object = .empty };
            },
            .Array => blk: {
                if (array_lookup.get(@intCast(i)))
                    |arr_list_idx|
                {
                    if (block.array_blocks())
                        |ab|
                    {
                        if (arr_list_idx < ab.len())
                        {
                            break :blk .{
                                .array = try fb_block_to_metadata_array(
                                    allocator,
                                    ab.get(arr_list_idx),
                                ),
                            };
                        }
                    }
                }
                break :blk .{ .array = .init(allocator) };
            },
        };

        map.putAssumeCapacity(key, value);
    }

    return map;
}

/// Convert single-table columnar MetadataMap to MetadataMap
fn fb_to_metadata_map_single_table(
    allocator: Allocator,
    fb_map: tlb.MetadataMap,
) !MetadataMap
{
    const hashes_vec = fb_map.hashes() orelse return .empty;
    const offsets_vec = fb_map.block_offsets() orelse return .empty;
    const lengths_vec = fb_map.block_lengths() orelse return .empty;
    const all_keys_vec = fb_map.all_keys() orelse return .empty;
    const all_types_vec = fb_map.all_types() orelse return .empty;
    const all_scalars_vec = fb_map.all_scalars() orelse return .empty;

    const hash_count = hashes_vec.len();
    if (hash_count == 0)
    {
        return .empty;
    }

    // Get optional string and nested vectors
    const string_values_vec = fb_map.string_values();
    const string_key_indices_vec = fb_map.string_key_indices();
    const string_value_indices_vec = fb_map.string_value_indices();
    const nested_blocks_vec = fb_map.nested_blocks();
    const nested_key_indices_vec = fb_map.nested_key_indices();
    const nested_block_indices_vec = fb_map.nested_block_indices();

    // Build lookup tables for string and nested indices
    // These map flat_idx -> string_values index or nested_blocks index
    var string_lookup = std.AutoHashMap(u32, u32).init(allocator);
    defer string_lookup.deinit();

    if (string_key_indices_vec)
        |ski|
    {
        if (string_value_indices_vec)
            |svi|
        {
            const len = @min(ski.len(), svi.len());
            for (0..len)
                |i|
            {
                try string_lookup.put(ski.get(i), svi.get(i));
            }
        }
    }

    var nested_lookup = std.AutoHashMap(u32, u32).init(allocator);
    defer nested_lookup.deinit();

    if (nested_key_indices_vec)
        |nki|
    {
        if (nested_block_indices_vec)
            |nbi|
        {
            const len = @min(nki.len(), nbi.len());
            for (0..len)
                |i|
            {
                try nested_lookup.put(nki.get(i), nbi.get(i));
            }
        }
    }

    var map: MetadataMap = .empty;
    errdefer json_metadata.deinit(allocator, .{ .object = map });
    try map.ensureTotalCapacity(allocator, hash_count);

    for (0..hash_count)
        |hash_idx|
    {
        const hash = try allocator.dupe(u8, hashes_vec.get(hash_idx));
        errdefer allocator.free(hash);
        const offset = offsets_vec.get(hash_idx);
        const length = lengths_vec.get(hash_idx);

        // Build the KV map for this hash
        var kv: MetadataMap = .empty;
        errdefer json_metadata.deinit(allocator, .{ .object = kv });
        try kv.ensureTotalCapacity(allocator, length);

        for (0..length)
            |i|
        {
            const flat_idx = offset + @as(u32, @intCast(i));
            const key = try allocator.dupe(u8, all_keys_vec.get(flat_idx));
            errdefer allocator.free(key);
            const value_type: tlb.MetadataType = @enumFromInt(
                all_types_vec.get(flat_idx),
            );
            const scalar = all_scalars_vec.get(flat_idx);

            const value: MetadataValue = switch (value_type) {
                .Null => .null,
                .Bool => .{ .bool = scalar.bool_val },
                .Int => .{ .integer = scalar.int_val },
                .Float => .{ .float = scalar.float_val },
                .String => blk: {
                    if (string_lookup.get(flat_idx))
                        |str_idx|
                    {
                        if (string_values_vec)
                            |sv|
                        {
                            if (str_idx < sv.len())
                            {
                                break :blk .{
                                    .string = try allocator.dupe(
                                        u8,
                                        sv.get(str_idx),
                                    ),
                                };
                            }
                        }
                    }
                    break :blk .{ .string = "" };
                },
                .KV => blk: {
                    if (nested_lookup.get(flat_idx))
                        |blk_idx|
                    {
                        if (nested_blocks_vec)
                            |nb|
                        {
                            if (blk_idx < nb.len())
                            {
                                break :blk .{
                                    .object = try fb_block_to_metadata_kv(
                                        allocator,
                                        nb.get(blk_idx),
                                    ),
                                };
                            }
                        }
                    }
                    break :blk .{ .object = .empty };
                },
                .Array => blk: {
                    // Arrays are stored as MetadataBlock in nested_blocks
                    if (nested_lookup.get(flat_idx))
                        |blk_idx|
                    {
                        if (nested_blocks_vec)
                            |nb|
                        {
                            if (blk_idx < nb.len())
                            {
                                break :blk .{
                                    .array = try fb_block_to_metadata_array(
                                        allocator,
                                        nb.get(blk_idx),
                                    ),
                                };
                            }
                        }
                    }
                    break :blk .{ .array = .init(allocator) };
                },
            };

            kv.putAssumeCapacity(key, value);
        }

        map.putAssumeCapacity(hash, .{ .object = kv });
    }

    // unwrap the values stored as `{ "": value }`
    if (fb_map.wrapped_indices())
        |wrapped|
    {
        for (0..wrapped.len())
            |w|
        {
            const index = wrapped.get(w);
            if (index >= map.count())
            {
                return error.InvalidData;
            }
            const slot = &map.values()[index];
            var wrapper = slot.object;
            const value = wrapper.get("") orelse return error.InvalidData;
            const key = wrapper.keys()[0];
            wrapper.deinit(allocator);
            allocator.free(key);
            slot.* = value;
        }
    }

    return map;
}

// ----------------------------------------------------------------------------
// Schema enums <-> TLB enums
// ----------------------------------------------------------------------------

/// Convert between a schema enum (or union tag) and its TLB mirror, which
/// declares the same values in the same order (checked at compile time,
/// ignoring case and underscores).
fn convert_enum(
    comptime To: type,
    value: anytype,
) To
{
    const From = @TypeOf(value);
    comptime {
        const from_names = @typeInfo(From).@"enum".field_names;
        const to_names = @typeInfo(To).@"enum".field_names;
        if (from_names.len != to_names.len)
        {
            @compileError("enum mismatch: " ++ @typeName(From));
        }
        for (from_names, to_names)
            |from_name, to_name|
        {
            if (!same_enum_name(from_name, to_name))
            {
                @compileError(
                    "enum mismatch: " ++ from_name ++ " vs " ++ to_name,
                );
            }
        }
    }
    const Tag = @typeInfo(To).@"enum".tag_type;
    return @enumFromInt(@as(Tag, @intCast(@intFromEnum(value))));
}

fn same_enum_name(
    comptime a: []const u8,
    comptime b: []const u8,
) bool
{
    var i: usize = 0;
    var j: usize = 0;
    while (true)
    {
        while (i < a.len and a[i] == '_') i += 1;
        while (j < b.len and b[j] == '_') j += 1;
        if (i == a.len or j == b.len)
        {
            return i == a.len and j == b.len;
        }
        if (std.ascii.toLower(a[i]) != std.ascii.toLower(b[j]))
        {
            return false;
        }
        i += 1;
        j += 1;
    }
}

// ----------------------------------------------------------------------------
// Schema -> FlatBuffers
// ----------------------------------------------------------------------------

/// Encodes schema values into a FlatBuffers builder, collecting clip and
/// marker metadata into the document's metadata map.
const Encoder = struct {
    builder: *flatbuffers.Builder,
    scratch: Allocator,
    collector: doc_metadata.Collector,
    with_metadata: bool,

    fn interval(
        value: opentime.ContinuousInterval,
    ) tlb.ContinuousBounds
    {
        return .{ .start = value.start.as(f64), .end = value.end.as(f64) };
    }

    fn maybe_interval(
        maybe_value: ?opentime.ContinuousInterval,
    ) ?tlb.ContinuousBounds
    {
        const value = maybe_value orelse return null;
        return interval(value);
    }

    fn bounds(
        self: *Encoder,
        maybe_interval_s: ?opentime.ContinuousInterval,
        maybe_partition: ?sampling.SampleIndexGenerator,
        policy: schema.BoundsWritePolicy,
    ) !?tlb.Bounds
    {
        const file = (
            try bounds_m.to_file(maybe_interval_s, maybe_partition, policy)
        ) orelse return null;
        return try self.builder.writeTable(
            tlb.Bounds,
            switch (file) {
                .continuous => |c| .{
                    .bounds_type = .Continuous,
                    .continuous = .{ .start = c[0], .end = c[1] },
                },
                .discrete => |d| .{
                    .bounds_type = .Discrete,
                    .discrete = .{ .start = d[0], .end = d[1] },
                },
            },
        );
    }

    /// The stored hash of `maybe_json` (0: no metadata).
    fn metadata_hash(
        self: *Encoder,
        maybe_json: ?std.json.Value,
    ) !u64
    {
        if (!self.with_metadata)
        {
            return 0;
        }
        const json = maybe_json orelse return 0;
        return doc_metadata.key_to_hash(try self.collector.add(json)).?;
    }

    fn markers(
        self: *Encoder,
        items: []const schema.Marker,
    ) !?[]tlb.Marker
    {
        if (items.len == 0)
        {
            return null;
        }
        const result = try self.scratch.alloc(tlb.Marker, items.len);
        for (items, result)
            |marker, *slot|
        {
            slot.* = try self.builder.writeTable(
                tlb.Marker,
                .{
                    .name = marker.name,
                    .marked_range = interval(marker.marked_range),
                    .color = convert_enum(tlb.MarkerColor, marker.color),
                    .comment = marker.comment,
                    .metadata_hash = try self.metadata_hash(
                        marker.maybe_metadata_json,
                    ),
                },
            );
        }
        return result;
    }

    fn sample_index_generator(
        self: *Encoder,
        maybe_sig: ?sampling.SampleIndexGenerator,
    ) !?tlb.SampleIndexGenerator
    {
        const sig = maybe_sig orelse return null;
        return try self.builder.writeTable(
            tlb.SampleIndexGenerator,
            .{
                .sample_rate_hz_type = switch (sig.sample_rate_hz) {
                    .Integer => |rate| .{
                        .IntRate = try self.builder.writeTable(
                            tlb.IntRate,
                            .{ .value = rate },
                        ),
                    },
                    .Rational => |rate| .{
                        .RationalRate = try self.builder.writeTable(
                            tlb.RationalRate,
                            .{ .num = rate.num, .den = rate.den },
                        ),
                    },
                },
                .start_index = sig.start_index,
            },
        );
    }

    fn media(
        self: *Encoder,
        value: schema.MediaReference,
    ) !tlb.MediaReference
    {
        return try self.builder.writeTable(
            tlb.MediaReference,
            .{
                .data_reference_type = try self.data_reference(
                    value.data_reference,
                ),
                .bounds = try self.bounds(
                    value.maybe_bounds_s,
                    value.maybe_discrete_partition,
                    value.bounds_write_policy,
                ),
                .domain = try self.builder.writeTable(
                    tlb.Domain,
                    .{
                        .domain_type = convert_enum(
                            tlb.DomainType,
                            std.meta.activeTag(value.domain),
                        ),
                        .other_name = switch (value.domain) {
                            .other => |name| name,
                            else => null,
                        },
                    },
                ),
                .discrete_partition = try self.sample_index_generator(
                    value.maybe_discrete_partition,
                ),
                .interpolating = convert_enum(
                    tlb.MediaInterpolationType,
                    value.interpolating,
                ),
            },
        );
    }

    fn data_reference(
        self: *Encoder,
        value: schema.MediaDataReference,
    ) !tlb.MediaDataReference
    {
        return switch (value) {
            .uri => |uri| .{
                .URIReference = try self.builder.writeTable(
                    tlb.URIReference,
                    .{ .target_uri = uri.target_uri },
                ),
            },
            .signal => |signal| .{
                .SignalReference = try self.builder.writeTable(
                    tlb.SignalReference,
                    .{
                        .signal_generator = try self.builder.writeTable(
                            tlb.SignalGenerator,
                            .{
                                .frequency_hz = signal.signal_generator.frequency_hz,
                                .amplitude = signal.signal_generator.amplitude,
                                .duration_s = signal.signal_generator.duration_s.as(f64),
                                .signal = convert_enum(
                                    tlb.Signal,
                                    signal.signal_generator.signal,
                                ),
                            },
                        ),
                    },
                ),
            },
            .image_sequence => |seq| .{
                .ImageSequenceReference = try self.builder.writeTable(
                    tlb.ImageSequenceReference,
                    .{
                        .target_url_base = seq.target_url_base,
                        .name_prefix = seq.name_prefix,
                        .name_suffix = seq.name_suffix,
                        .frame_zero_padding = seq.frame_zero_padding,
                        .missing_frame_policy = convert_enum(
                            tlb.MissingFramePolicy,
                            seq.missing_frame_policy,
                        ),
                    },
                ),
            },
            .null => .{
                .NullReference = try self.builder.writeTable(
                    tlb.NullReference,
                    .{},
                ),
            },
        };
    }

    fn topology(
        self: *Encoder,
        value: topology_m.Topology,
    ) !tlb.Topology
    {
        const mappings = try self.scratch.alloc(
            tlb.MappingWrapper,
            value.mappings.len,
        );
        for (value.mappings, mappings)
            |mapping, *slot|
        {
            slot.* = try self.builder.writeTable(
                tlb.MappingWrapper,
                switch (mapping) {
                    .affine => |affine| .{
                        .mapping_type = .Affine,
                        .affine = try self.builder.writeTable(
                            tlb.MappingAffine,
                            .{
                                .input_bounds_start = affine.input_bounds_val.start.as(f64),
                                .input_bounds_end = affine.input_bounds_val.end.as(f64),
                                .transform = .{
                                    .offset = affine.input_to_output_xform.offset.as(f64),
                                    .scale = affine.input_to_output_xform.scale.as(f64),
                                },
                            },
                        ),
                    },
                    .linear => |linear| linear_blk: {
                        const curve_knots = linear.input_to_output_curve.knots;
                        const knots = try self.scratch.alloc(
                            tlb.ControlPoint,
                            curve_knots.len,
                        );
                        for (curve_knots, knots)
                            |knot, *knot_slot|
                        {
                            knot_slot.* = .{
                                .in_val = knot.in.as(f64),
                                .out_val = knot.out.as(f64),
                            };
                        }
                        const extents = (
                            linear.input_to_output_curve.extents_input()
                            orelse opentime.ContinuousInterval.init(
                                .{ .start = 0, .end = 0 },
                            )
                        );
                        break :linear_blk .{
                            .mapping_type = .Linear,
                            .linear = try self.builder.writeTable(
                                tlb.MappingLinear,
                                .{
                                    .input_bounds_start = extents.start.as(f64),
                                    .input_bounds_end = extents.end.as(f64),
                                    .knots = knots,
                                },
                            ),
                        };
                    },
                    .empty => |empty| .{
                        .mapping_type = .Empty,
                        .empty = try self.builder.writeTable(
                            tlb.MappingEmpty,
                            .{ .defined_range = interval(empty.defined_range) },
                        ),
                    },
                },
            );
        }
        return try self.builder.writeTable(
            tlb.Topology,
            .{ .mappings = mappings },
        );
    }

    fn children(
        self: *Encoder,
        items: []const Handle,
    ) !?[]tlb.ComposableWrapper
    {
        if (items.len == 0)
        {
            return null;
        }
        const result = try self.scratch.alloc(tlb.ComposableWrapper, items.len);
        for (items, result)
            |item_handle, *slot|
        {
            slot.* = try self.item(item_handle);
        }
        return result;
    }

    fn stack(
        self: *Encoder,
        value: schema.Stack,
    ) !tlb.Stack
    {
        return try self.builder.writeTable(
            tlb.Stack,
            .{
                .name = value.name,
                .bounds = maybe_interval(value.maybe_bounds_s),
                .children = try self.children(value.children),
                .markers = try self.markers(value.markers),
            },
        );
    }

    /// A timeline table.  The root's metadata map goes in the metadata
    /// segment (see `write_timeline`); a nested timeline keeps its own
    /// entries in its table.
    fn timeline(
        self: *Encoder,
        value: *const schema.Timeline,
        nested: bool,
    ) !tlb.Timeline
    {
        const own_map = (
            if (nested and self.with_metadata)
                doc_metadata.own_entries(value.metadata_map)
            else
                null
        );
        return try self.builder.writeTable(
            tlb.Timeline,
            .{
                .schema_version = versioning.CURRENT_SCHEMA_VERSION,
                .name = value.name,
                .tracks = try self.stack(value.tracks),
                .presentation_discrete_partitions = try self.partitions(
                    value.discrete_space_partitions.presentation,
                ),
                .metadata_map = (
                    if (own_map)
                        |map|
                        try metadata_map_to_fb(self.builder, self.scratch, map)
                    else
                        null
                ),
                .markers = try self.markers(value.markers),
            },
        );
    }

    fn partitions(
        self: *Encoder,
        value: schema.DiscretePartitionDomainMap,
    ) !?tlb.DiscretePartitionDomainMap
    {
        if (value.picture == null and value.audio == null)
        {
            return null;
        }
        return try self.builder.writeTable(
            tlb.DiscretePartitionDomainMap,
            .{
                .picture = try self.sample_index_generator(value.picture),
                .audio = try self.sample_index_generator(value.audio),
            },
        );
    }

    fn item(
        self: *Encoder,
        handle: Handle,
    ) anyerror!tlb.ComposableWrapper
    {
        const b = self.builder;
        return try b.writeTable(
            tlb.ComposableWrapper,
            switch (handle) {
                .clip => |clip| .{
                    .comp_type = .Clip,
                    .clip = try b.writeTable(
                        tlb.Clip,
                        .{
                            .name = clip.name,
                            .bounds = try self.bounds(
                                clip.maybe_bounds_s,
                                clip.media.maybe_discrete_partition,
                                clip.bounds_write_policy,
                            ),
                            .media = try self.media(clip.media),
                            .metadata_hash = try self.metadata_hash(
                                clip.maybe_metadata_json,
                            ),
                            .markers = try self.markers(clip.markers),
                        },
                    ),
                },
                .gap => |gap| .{
                    .comp_type = .Gap,
                    .gap = try b.writeTable(
                        tlb.Gap,
                        .{
                            .name = gap.name,
                            .bounds = interval(gap.bounds_s),
                            .markers = try self.markers(gap.markers),
                        },
                    ),
                },
                .track => |track| .{
                    .comp_type = .Track,
                    .track = try b.writeTable(
                        tlb.Track,
                        .{
                            .name = track.name,
                            .bounds = maybe_interval(track.maybe_bounds_s),
                            .children = try self.children(track.children),
                            .markers = try self.markers(track.markers),
                        },
                    ),
                },
                .stack => |value| .{
                    .comp_type = .Stack,
                    .stack = try self.stack(value.*),
                },
                .warp => |warp| .{
                    .comp_type = .Warp,
                    .warp = try b.writeTable(
                        tlb.Warp,
                        .{
                            .name = warp.name,
                            .child = try self.item(warp.child),
                            .transform = try self.topology(warp.transform),
                        },
                    ),
                },
                .transition => |transition| .{
                    .comp_type = .Transition,
                    .transition = try b.writeTable(
                        tlb.Transition,
                        .{
                            .name = transition.name,
                            .container = try self.stack(transition.container),
                            .kind = transition.kind,
                            .bounds = maybe_interval(transition.maybe_bounds_s),
                        },
                    ),
                },
                .timeline => |value| .{
                    .comp_type = .Timeline,
                    .timeline = try self.timeline(value, true),
                },
                .collection => return error.NestedCollection,
            },
        );
    }
};

// ----------------------------------------------------------------------------
// FlatBuffers -> Schema
// ----------------------------------------------------------------------------

/// Decodes FlatBuffers tables into schema values allocated with `scratch`
/// (strings borrow from the buffer; `read_*` deep-copies the result), and
/// resolves clip and marker metadata against the document's map.
const Decoder = struct {
    scratch: Allocator,
    resolver: doc_metadata.Resolver,
    /// Ignore metadata (`.all_except_metadata`).
    skip_metadata: bool,

    fn string(
        maybe_value: ?[:0]const u8,
    ) []const u8
    {
        return maybe_value orelse "";
    }

    fn interval(
        value: tlb.ContinuousBounds,
    ) opentime.ContinuousInterval
    {
        return .init(.{ .start = value.start, .end = value.end });
    }

    fn maybe_interval(
        maybe_value: ?tlb.ContinuousBounds,
    ) ?opentime.ContinuousInterval
    {
        const value = maybe_value orelse return null;
        return interval(value);
    }

    fn file_bounds(
        maybe_value: ?tlb.Bounds,
    ) ?bounds_m.FileBounds
    {
        const value = maybe_value orelse return null;
        return switch (value.bounds_type()) {
            .Continuous => cont: {
                const c = value.continuous() orelse break :cont null;
                break :cont .{ .continuous = .{ c.start, c.end } };
            },
            .Discrete => disc: {
                const d = value.discrete() orelse break :disc null;
                break :disc .{ .discrete = .{ d.start, d.end } };
            },
        };
    }

    fn metadata(
        self: *Decoder,
        hash: u64,
    ) !?std.json.Value
    {
        if (self.skip_metadata or hash == 0)
        {
            return null;
        }
        const key = doc_metadata.hash_to_key(hash);
        return try self.resolver.resolve(&key, null);
    }

    /// Free the metadata in a partly built value (for error paths): the
    /// rest lives in `scratch`.
    fn free(
        self: *const Decoder,
        comptime T: type,
        value: T,
    ) void
    {
        reflect.free_json(T, self.resolver.allocator, value);
    }

    fn markers(
        self: *Decoder,
        maybe_items: ?flatbuffers.Vector(tlb.Marker),
    ) ![]schema.Marker
    {
        const items = maybe_items orelse return &.{};
        const result = try self.scratch.alloc(schema.Marker, items.len());
        var done: usize = 0;
        errdefer self.free([]schema.Marker, result[0..done]);
        for (result, 0..)
            |*slot, i|
        {
            const marker = items.get(i);
            slot.* = .{
                .name = string(marker.name()),
                .marked_range = (
                    if (marker.marked_range())
                        |range|
                        interval(range)
                    else
                        .init(.{ .start = 0, .end = 0 })
                ),
                .color = convert_enum(schema.MarkerColor, marker.color()),
                .comment = string(marker.comment()),
                .maybe_metadata_json = try self.metadata(
                    marker.metadata_hash(),
                ),
            };
            done = i + 1;
        }
        return result;
    }

    fn sample_index_generator(
        maybe_value: ?tlb.SampleIndexGenerator,
    ) ?sampling.SampleIndexGenerator
    {
        const value = maybe_value orelse return null;
        return .{
            .sample_rate_hz = switch (value.sample_rate_hz_type()) {
                .IntRate => |rate| .{ .Integer = rate.value() },
                .RationalRate => |rate| .{
                    .Rational = .{ .num = rate.num(), .den = rate.den() },
                },
                .NONE => .{ .Integer = 1 },
            },
            .start_index = value.start_index(),
        };
    }

    fn media(
        maybe_value: ?tlb.MediaReference,
    ) !schema.MediaReference
    {
        const value = maybe_value orelse return error.InvalidData;
        const partition = sample_index_generator(value.discrete_partition());
        const file = file_bounds(value.bounds());
        return .{
            .data_reference = try data_reference(value.data_reference_type()),
            .maybe_bounds_s = try bounds_m.from_file(file, partition),
            .bounds_write_policy = bounds_m.policy_of(file),
            .domain = if (value.domain())
                |d|
                switch (d.domain_type()) {
                    .Time => .time,
                    .Picture => .picture,
                    .Audio => .audio,
                    .Metadata => .metadata,
                    .Other => .{ .other = string(d.other_name()) },
                }
            else
                .time,
            .maybe_discrete_partition = partition,
            .interpolating = convert_enum(
                schema.ResamplingBehavior,
                value.interpolating(),
            ),
        };
    }

    fn data_reference(
        value: tlb.MediaDataReference,
    ) !schema.MediaDataReference
    {
        return switch (value) {
            .URIReference => |uri| .{
                .uri = .{ .target_uri = uri.target_uri() },
            },
            .SignalReference => |signal| sig_blk: {
                const gen = signal.signal_generator() orelse {
                    return error.InvalidData;
                };
                break :sig_blk .{
                    .signal = .{
                        .signal_generator = .{
                            .frequency_hz = gen.frequency_hz(),
                            .amplitude = gen.amplitude(),
                            .duration_s = .init(gen.duration_s()),
                            .signal = convert_enum(
                                @FieldType(sampling.SignalGenerator, "signal"),
                                gen.signal(),
                            ),
                        },
                    },
                };
            },
            .ImageSequenceReference => |seq| .{
                .image_sequence = .{
                    .target_url_base = seq.target_url_base(),
                    .name_prefix = string(seq.name_prefix()),
                    .name_suffix = string(seq.name_suffix()),
                    .frame_zero_padding = seq.frame_zero_padding(),
                    .missing_frame_policy = convert_enum(
                        schema.ImageSequenceReference.MissingFramePolicy,
                        seq.missing_frame_policy(),
                    ),
                },
            },
            .NullReference, .NONE => .null,
        };
    }

    fn topology(
        self: *Decoder,
        maybe_value: ?tlb.Topology,
    ) !topology_m.Topology
    {
        const value = maybe_value orelse return .{ .mappings = &.{} };
        const fb_mappings = value.mappings() orelse {
            return .{ .mappings = &.{} };
        };
        const mappings = try self.scratch.alloc(
            topology_m.Mapping,
            fb_mappings.len(),
        );
        for (mappings, 0..)
            |*slot, i|
        {
            const wrapper = fb_mappings.get(i);
            slot.* = switch (wrapper.mapping_type()) {
                .Affine => affine_blk: {
                    const affine = wrapper.affine() orelse {
                        return error.InvalidData;
                    };
                    const xform = affine.transform() orelse {
                        return error.InvalidData;
                    };
                    break :affine_blk (topology_m.MappingAffine{
                        .input_bounds_val = .init(
                            .{
                                .start = affine.input_bounds_start(),
                                .end = affine.input_bounds_end(),
                            },
                        ),
                        .input_to_output_xform = .{
                            .offset = .init(xform.offset),
                            .scale = .init(xform.scale),
                        },
                    }).mapping();
                },
                .Linear => linear_blk: {
                    const linear = wrapper.linear() orelse {
                        return error.InvalidData;
                    };
                    const fb_knots = linear.knots();
                    const count = if (fb_knots) |k| k.len() else 0;
                    const knots = try self.scratch.alloc(
                        curve.ControlPoint,
                        count,
                    );
                    for (knots, 0..)
                        |*knot, k|
                    {
                        const point = fb_knots.?.get(k);
                        knot.* = .init(
                            .{ .in = point.in_val, .out = point.out_val },
                        );
                    }
                    break :linear_blk (topology_m.MappingCurveLinearMonotonic{
                        .input_to_output_curve = .{ .knots = knots },
                    }).mapping();
                },
                .Empty => empty_blk: {
                    const empty = wrapper.empty() orelse {
                        break :empty_blk topology_m.MappingEmpty.empty_infinite.mapping();
                    };
                    const range = empty.defined_range() orelse {
                        break :empty_blk topology_m.MappingEmpty.empty_infinite.mapping();
                    };
                    break :empty_blk (topology_m.MappingEmpty{
                        .defined_range = interval(range),
                    }).mapping();
                },
            };
        }
        return .{ .mappings = mappings };
    }

    fn children(
        self: *Decoder,
        maybe_items: ?flatbuffers.Vector(tlb.ComposableWrapper),
    ) anyerror![]Handle
    {
        const items = maybe_items orelse return &.{};
        const result = try self.scratch.alloc(Handle, items.len());
        var done: usize = 0;
        errdefer self.free([]Handle, result[0..done]);
        for (result, 0..)
            |*slot, i|
        {
            slot.* = try self.item(items.get(i));
            done = i + 1;
        }
        return result;
    }

    fn stack(
        self: *Decoder,
        maybe_value: ?tlb.Stack,
    ) !schema.Stack
    {
        const value = maybe_value orelse return .empty;
        const items = try self.children(value.children());
        errdefer self.free([]Handle, items);
        return .{
            .name = string(value.name()),
            .maybe_bounds_s = maybe_interval(value.bounds()),
            .children = items,
            .markers = try self.markers(value.markers()),
        };
    }

    fn partitions(
        maybe_value: ?tlb.DiscretePartitionDomainMap,
    ) schema.DiscretePartitionDomainMap
    {
        const value = maybe_value orelse return .no_discretizations;
        return .{
            .picture = sample_index_generator(value.picture()),
            .audio = sample_index_generator(value.audio()),
        };
    }

    /// A timeline table, except for the root's metadata map (see
    /// `read_timeline`); a nested timeline's own entries are in its table.
    fn timeline(
        self: *Decoder,
        value: tlb.Timeline,
        nested: bool,
    ) !schema.Timeline
    {
        const tracks = try self.stack(value.tracks());
        errdefer self.free(schema.Stack, tracks);
        const timeline_markers = try self.markers(value.markers());
        errdefer self.free([]schema.Marker, timeline_markers);
        return .{
            .name = string(value.name()),
            .tracks = tracks,
            .discrete_space_partitions = .{
                .presentation = partitions(
                    value.presentation_discrete_partitions(),
                ),
            },
            .markers = timeline_markers,
            .metadata_map = (
                if (!nested or self.skip_metadata) null
                else if (value.metadata_map())
                    |fb_map|
                    std.json.Value{
                        .object = try fb_to_metadata_map_single_table(
                            self.resolver.allocator,
                            fb_map,
                        ),
                    }
                else
                    null
            ),
        };
    }

    /// A heap copy of `value` (in `scratch`) as a handle.
    fn handle(
        self: *Decoder,
        value: anytype,
    ) !Handle
    {
        errdefer self.free(@TypeOf(value), value);
        const ptr = try self.scratch.create(@TypeOf(value));
        ptr.* = value;
        return .init(ptr);
    }

    fn item(
        self: *Decoder,
        wrapper: tlb.ComposableWrapper,
    ) anyerror!Handle
    {
        switch (wrapper.comp_type()) {
            .Clip => {
                const clip = wrapper.clip() orelse return error.InvalidData;
                const value_media = try media(clip.media());
                const file = file_bounds(clip.bounds());
                const maybe_bounds_s = try bounds_m.from_file(
                    file,
                    value_media.maybe_discrete_partition,
                );
                const maybe_metadata = try self.metadata(clip.metadata_hash());
                errdefer self.free(?std.json.Value, maybe_metadata);
                return try self.handle(
                    schema.Clip{
                        .name = string(clip.name()),
                        .maybe_bounds_s = maybe_bounds_s,
                        .bounds_write_policy = bounds_m.policy_of(file),
                        .media = value_media,
                        .maybe_metadata_json = maybe_metadata,
                        .markers = try self.markers(clip.markers()),
                    },
                );
            },
            .Gap => {
                const gap = wrapper.gap() orelse return error.InvalidData;
                return try self.handle(
                    schema.Gap{
                        .name = string(gap.name()),
                        .bounds_s = (
                            maybe_interval(gap.bounds())
                            orelse return error.InvalidData
                        ),
                        .markers = try self.markers(gap.markers()),
                    },
                );
            },
            .Track => {
                const track = wrapper.track() orelse return error.InvalidData;
                const items = try self.children(track.children());
                errdefer self.free([]Handle, items);
                return try self.handle(
                    schema.Track{
                        .name = string(track.name()),
                        .maybe_bounds_s = maybe_interval(track.bounds()),
                        .children = items,
                        .markers = try self.markers(track.markers()),
                    },
                );
            },
            .Stack => {
                const value = wrapper.stack() orelse return error.InvalidData;
                return try self.handle(try self.stack(value));
            },
            .Warp => {
                const warp = wrapper.warp() orelse return error.InvalidData;
                const child = warp.child() orelse return error.InvalidData;
                const child_item = try self.item(child);
                errdefer self.free(Handle, child_item);
                return try self.handle(
                    schema.Warp{
                        .name = string(warp.name()),
                        .child = child_item,
                        .transform = try self.topology(warp.transform()),
                    },
                );
            },
            .Transition => {
                const transition = (
                    wrapper.transition() orelse return error.InvalidData
                );
                return try self.handle(
                    schema.Transition{
                        .name = string(transition.name()),
                        .container = try self.stack(transition.container()),
                        .kind = transition.kind(),
                        .maybe_bounds_s = maybe_interval(transition.bounds()),
                    },
                );
            },
            .Timeline => {
                const value = (
                    wrapper.timeline() orelse return error.InvalidData
                );
                return try self.handle(try self.timeline(value, true));
            },
        }
    }
};

/// `data` as an 8-byte aligned slice (FlatBuffers requires it), copied into
/// `scratch` if needed.
fn aligned(
    scratch: Allocator,
    data: []const u8,
) ![]align(8) const u8
{
    if (@intFromPtr(data.ptr) % 8 == 0)
    {
        return @alignCast(data);
    }
    const copy = try scratch.alignedAlloc(u8, .@"8", data.len);
    @memcpy(copy, data);
    return copy;
}

// ----------------------------------------------------------------------------
// Timeline documents (.tlb)
// ----------------------------------------------------------------------------
//
// [0..16]                 header (magic, format version, metadata offset)
// [16..metadata_offset]   Timeline table (its metadata_map is not set)
// [metadata_offset..]     MetadataMap table: the document's metadata map
//                         (only if metadata_offset > 0)
//
// The separate metadata segment lets readers skip metadata entirely.

/// Write `doc` as a TLB document.  Metadata is stored by hash unless
/// `metadata_mode` is `.no_metadata`.
fn write_timeline(
    allocator: Allocator,
    doc: format_m.Document(*schema.Timeline),
    metadata_mode: format_m.WriteOptions.MetadataMode,
    writer: *std.Io.Writer,
) !void
{
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const scratch = arena.allocator();

    const enable_timing = build_options.enable_tlb_timing;
    var last_ts: u64 = if (enable_timing) std.c.mach_absolute_time() else 0;

    var builder = try flatbuffers.Builder.init(scratch);
    var encoder: Encoder = .{
        .builder = &builder,
        .scratch = scratch,
        .collector = .{ .scratch = scratch },
        .with_metadata = metadata_mode != .no_metadata,
    };
    const root = try encoder.timeline(doc.content, false);
    try builder.writeRoot(tlb.Timeline, root);
    const timeline_bytes = try builder.writeAlloc(scratch);
    if (enable_timing)
    {
        std.debug.print("  [TLB] Timeline build: {d:.3}ms\n", .{lap(&last_ts)});
    }

    if (encoder.with_metadata)
    {
        try encoder.collector.add_own(doc.content.metadata_map);
    }
    var metadata_bytes: []const u8 = &.{};
    if (encoder.collector.result())
        |map|
    {
        var metadata_builder = try flatbuffers.Builder.init(scratch);
        const fb_map = (
            try metadata_map_to_fb(&metadata_builder, scratch, map)
        ).?;
        try metadata_builder.writeRoot(tlb.MetadataMap, fb_map);
        metadata_bytes = try metadata_builder.writeAlloc(scratch);
    }
    if (enable_timing)
    {
        std.debug.print("  [TLB] Metadata build: {d:.3}ms\n", .{lap(&last_ts)});
    }

    const metadata_offset: u64 = (
        if (metadata_bytes.len > 0) TLB_HEADER_SIZE + timeline_bytes.len
        else 0
    );
    try write_header(writer, metadata_offset);
    try writer.writeAll(timeline_bytes);
    try writer.writeAll(metadata_bytes);
}

/// Read a TLB document.  The result owns all of its memory (decoding
/// happens in a scratch arena, then the result is deep-copied).
fn read_timeline(
    allocator: Allocator,
    data: []const u8,
    content_filter: format_m.ReadOptions.ContentFilter,
) !format_m.Document(*schema.Timeline)
{
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const scratch = arena.allocator();

    const header = try read_header(data);
    const has_metadata = (
        header.metadata_offset > TLB_HEADER_SIZE
        and header.metadata_offset < data.len
    );
    const timeline_end: usize = (
        if (has_metadata) @intCast(header.metadata_offset)
        else data.len
    );

    const fb_timeline = try flatbuffers.decodeRoot(
        tlb.Timeline,
        try aligned(scratch, data[TLB_HEADER_SIZE..timeline_end]),
    );
    try check_readable_version(fb_timeline.schema_version());

    // metadata is decoded with `allocator` and handed to the result
    var decoder: Decoder = .{
        .scratch = scratch,
        .resolver = .{ .allocator = allocator, .scratch = scratch },
        .skip_metadata = content_filter == .all_except_metadata,
    };
    errdefer decoder.resolver.deinit();
    if (has_metadata and !decoder.skip_metadata)
    {
        const fb_map = try flatbuffers.decodeRoot(
            tlb.MetadataMap,
            try aligned(scratch, data[timeline_end..]),
        );
        decoder.resolver.maybe_map = try fb_to_metadata_map_single_table(
            allocator,
            fb_map,
        );
    }

    const result = try scratch.create(schema.Timeline);
    result.* = try decoder.timeline(fb_timeline, false);
    errdefer decoder.free(schema.Timeline, result.*);
    result.metadata_map = try decoder.resolver.take_unreferenced();

    return .{
        .schema_version = versioning.CURRENT_SCHEMA_VERSION,
        .content = try reflect.deep_clone_with(
            *schema.Timeline,
            .move,
            allocator,
            result,
        ),
    };
}

// ----------------------------------------------------------------------------
// Collection documents (.tlcb)
// ----------------------------------------------------------------------------
//
// [0..16]   header ("TLCB", format version, 0)
// [16..]    Collection table, with the document's metadata map inline

/// Collection file format constants - uses "TLCB" magic to distinguish from
/// Timeline files
pub const TLCB_MAGIC: [4]u8 = .{ 'T', 'L', 'C', 'B' };

/// Write TLCB header (Collection binary format)
fn write_collection_header(
    writer: *std.Io.Writer,
    metadata_offset: u64,
) !void
{
    try writer.writeAll(&TLCB_MAGIC);
    try writer.writeInt(u32, TLB_FORMAT_VERSION, .big);
    try writer.writeInt(u64, metadata_offset, .big);
}

/// Read and validate TLCB header
fn read_collection_header(
    data: []const u8,
) !struct { version: u32, metadata_offset: u64 }
{
    if (data.len < TLB_HEADER_SIZE)
    {
        return error.InvalidData;
    }
    if (!std.mem.eql(u8, data[0..4], &TLCB_MAGIC))
    {
        return error.InvalidData;
    }
    const version = std.mem.readInt(u32, data[4..8], .big);
    const metadata_offset = std.mem.readInt(u64, data[8..16], .big);
    return .{ .version = version, .metadata_offset = metadata_offset };
}

/// Write `doc` as a TLCB document (see `write_timeline`).
fn write_collection(
    allocator: Allocator,
    doc: format_m.Document(*schema.Collection),
    metadata_mode: format_m.WriteOptions.MetadataMode,
    writer: *std.Io.Writer,
) !void
{
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const scratch = arena.allocator();

    var builder = try flatbuffers.Builder.init(scratch);
    var encoder: Encoder = .{
        .builder = &builder,
        .scratch = scratch,
        .collector = .{ .scratch = scratch },
        .with_metadata = metadata_mode != .no_metadata,
    };
    const children = try encoder.children(doc.content.children);
    if (encoder.with_metadata)
    {
        try encoder.collector.add_own(doc.content.maybe_metadata_json);
    }
    const root = try builder.writeTable(
        tlb.Collection,
        .{
            .schema_version = versioning.CURRENT_SCHEMA_VERSION,
            .name = doc.content.name,
            .description = doc.content.description,
            .children = children,
            .metadata_map = (
                if (encoder.collector.result())
                    |map|
                    try metadata_map_to_fb(&builder, scratch, map)
                else
                    null
            ),
        },
    );
    try builder.writeRoot(tlb.Collection, root);

    try write_collection_header(writer, 0);
    try writer.writeAll(try builder.writeAlloc(scratch));
}

/// Read a TLCB document (see `read_timeline`).
fn read_collection(
    allocator: Allocator,
    data: []const u8,
    content_filter: format_m.ReadOptions.ContentFilter,
) !format_m.Document(*schema.Collection)
{
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const scratch = arena.allocator();

    _ = try read_collection_header(data);
    const fb_collection = try flatbuffers.decodeRoot(
        tlb.Collection,
        try aligned(scratch, data[TLB_HEADER_SIZE..]),
    );
    try check_readable_version(fb_collection.schema_version());

    // metadata is decoded with `allocator` and handed to the result
    var decoder: Decoder = .{
        .scratch = scratch,
        .resolver = .{ .allocator = allocator, .scratch = scratch },
        .skip_metadata = content_filter == .all_except_metadata,
    };
    errdefer decoder.resolver.deinit();
    if (!decoder.skip_metadata)
    {
        if (fb_collection.metadata_map())
            |fb_map|
        {
            decoder.resolver.maybe_map = try fb_to_metadata_map_single_table(
                allocator,
                fb_map,
            );
        }
    }

    const result = try scratch.create(schema.Collection);
    result.* = .{
        .name = Decoder.string(fb_collection.name()),
        .description = Decoder.string(fb_collection.description()),
        .children = try decoder.children(fb_collection.children()),
    };
    errdefer decoder.free(schema.Collection, result.*);
    result.maybe_metadata_json = try decoder.resolver.take_unreferenced();

    return .{
        .schema_version = versioning.CURRENT_SCHEMA_VERSION,
        .content = try reflect.deep_clone_with(
            *schema.Collection,
            .move,
            allocator,
            result,
        ),
    };
}

// ----------------------------------------------------------------------------
// Codec interface (see adapter.zig)
// ----------------------------------------------------------------------------

/// TLB: timeline document in FlatBuffers.
pub const TimelineCodec = struct {
    pub fn read(
        allocator: Allocator,
        reader: *std.Io.Reader,
        options: format_m.ReadOptions,
    ) !format_m.Document(*schema.Timeline)
    {
        const buffer = try reader.allocRemaining(allocator, .unlimited);
        defer allocator.free(buffer);
        return try read_timeline(allocator, buffer, options.content_filter);
    }

    pub fn write(
        allocator: Allocator,
        doc: format_m.Document(*schema.Timeline),
        writer: *std.Io.Writer,
        options: format_m.WriteOptions,
    ) !void
    {
        try write_timeline(allocator, doc, options.metadata_mode, writer);
    }
};

/// TLCB: collection document in FlatBuffers.
pub const CollectionCodec = struct {
    pub fn read(
        allocator: Allocator,
        reader: *std.Io.Reader,
        options: format_m.ReadOptions,
    ) !format_m.Document(*schema.Collection)
    {
        const buffer = try reader.allocRemaining(allocator, .unlimited);
        defer allocator.free(buffer);
        return try read_collection(allocator, buffer, options.content_filter);
    }

    pub fn write(
        allocator: Allocator,
        doc: format_m.Document(*schema.Collection),
        writer: *std.Io.Writer,
        options: format_m.WriteOptions,
    ) !void
    {
        try write_collection(allocator, doc, options.metadata_mode, writer);
    }
};

// Tests
// ----------------------------------------------------------------------------

test "header: write and read round-trip"
{
    var buffer: [TLB_HEADER_SIZE]u8 = undefined;
    var stream: std.Io.Writer = .fixed(&buffer);
    const test_offset: u64 = 12345;
    try write_header(&stream, test_offset);
    const header = try read_header(&buffer);
    try std.testing.expectEqual(TLB_FORMAT_VERSION, header.version);
    try std.testing.expectEqual(test_offset, header.metadata_offset);
}

test "header: invalid magic number"
{
    const bad_data = [_]u8{
        'B',
        'A',
        'D',
        '!',
        0,
        0,
        0,
        1,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
    };
    try std.testing.expectError(error.InvalidData, read_header(&bad_data));
}


const ascii = @import("ascii.zig");
const fixtures = @import("test_fixtures.zig");

/// Test helper: encode `content` (a `*Timeline` / `*Collection`) with a
/// codec namespace into a buffer allocated with `allocator`.
fn test_encode(
    comptime Codec: type,
    allocator: Allocator,
    content: anytype,
    metadata_mode: format_m.WriteOptions.MetadataMode,
) ![]u8
{
    var out: std.Io.Writer.Allocating = .init(allocator);
    try Codec.write(
        allocator,
        .{
            .schema_version = versioning.CURRENT_SCHEMA_VERSION,
            .content = content,
        },
        &out.writer,
        .{ .metadata_mode = metadata_mode },
    );
    return out.written();
}

/// Test helper: decode `bytes` with a codec namespace.
fn test_decode(
    comptime Codec: type,
    allocator: Allocator,
    bytes: []const u8,
    content_filter: format_m.ReadOptions.ContentFilter,
) !@FieldType(
    @typeInfo(@typeInfo(@TypeOf(Codec.read)).@"fn".return_type.?)
        .error_union.payload,
    "content",
)
{
    var reader: std.Io.Reader = .fixed(bytes);
    return (
        try Codec.read(
            allocator,
            &reader,
            .{ .content_filter = content_filter },
        )
    ).content;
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
        inline for (.{ .hash_reference, .no_metadata })
            |mode|
        {
            const binary_data = try test_encode(case[0], allocator, case[2], mode);
            const back = try test_decode(case[0], allocator, binary_data, .all);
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
    const data = try test_encode(TimelineCodec, allocator, tl, .hash_reference);
    const header = try read_header(data);
    try std.testing.expect(header.metadata_offset > TLB_HEADER_SIZE);
    try std.testing.expect(header.metadata_offset < data.len);

    // the timeline segment alone decodes, without a metadata map
    const fb_timeline = try flatbuffers.decodeRoot(
        tlb.Timeline,
        try aligned(allocator, data[TLB_HEADER_SIZE..@intCast(header.metadata_offset)]),
    );
    try std.testing.expectEqualStrings("coverage", fb_timeline.name().?);
    try std.testing.expect(fb_timeline.metadata_map() == null);
    try std.testing.expectEqual(
        versioning.CURRENT_SCHEMA_VERSION,
        fb_timeline.schema_version(),
    );

    // no metadata: no segment
    const no_md = try test_encode(TimelineCodec, allocator, tl, .no_metadata);
    try std.testing.expectEqual(0, (try read_header(no_md)).metadata_offset);
    try std.testing.expect(no_md.len < data.len);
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

/// Expect every `.tlb` in `dir_path` to read to the same timeline as the
/// `.tla` beside it (compared through their TLA text).
fn expect_fixtures_match_tla(
    dir_path: []const u8,
) !void
{
    const io = std.testing.io;
    var dir = try std.Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true });
    defer dir.close(io);

    var count: usize = 0;
    var iter = dir.iterate();
    while (try iter.next(io))
        |entry|
    {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".tlb"))
        {
            continue;
        }
        var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer arena.deinit();
        const allocator = arena.allocator();

        const base = entry.name[0 .. entry.name.len - ".tlb".len];
        const tla_name = try std.fmt.allocPrint(allocator, "{s}.tla", .{base});
        const tla = try dir.readFileAlloc(io, tla_name, allocator, .unlimited);
        const tlb_data = try dir.readFileAlloc(io, entry.name, allocator, .unlimited);

        var reader: std.Io.Reader = .fixed(tla);
        const from_tla = (try ascii.TimelineCodec.read(allocator, &reader, .{})).content;
        const from_tlb = try test_decode(TimelineCodec, allocator, tlb_data, .all);
        std.testing.expectEqualStrings(
            try test_encode(ascii.TimelineCodec, allocator, from_tla, .hash_reference),
            try test_encode(ascii.TimelineCodec, allocator, from_tlb, .hash_reference),
        )
        catch |err| {
            std.debug.print("(fixture: {s}/{s})\n", .{ dir_path, entry.name });
            return err;
        };
        count += 1;
    }
    try std.testing.expect(count > 0);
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
    const data = try test_encode(TimelineCodec, allocator, tl, .hash_reference);
    tl.markers[0].maybe_metadata_json = null;
    const other = try test_encode(TimelineCodec, allocator, tl, .hash_reference);

    const offset: usize = @intCast((try read_header(data)).metadata_offset);
    const other_offset: usize = @intCast((try read_header(other)).metadata_offset);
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
