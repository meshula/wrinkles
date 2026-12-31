//! Ownership helpers for metadata stored as `std.json.Value` on schema
//! objects.
//!
//! Schema objects (Clip, Timeline, Collection) own their metadata: every
//! string, array and object in it is allocated with the allocator the schema
//! object was built with, and is freed by the object's `deinit`.  Use `clone`
//! to take a copy of metadata owned by someone else (e.g. a JSON parse
//! arena).
//!
//! Metadata values are objects, arrays, strings, integers, floats, bools and
//! null.  `clone` converts `.number_string` (which `std.json` produces for
//! integers that do not fit in an i64) to a float, so owned metadata never
//! contains one, and the writers reject it.
//!
//! `hash_key` gives the content key under which files store metadata.

const std = @import("std");

/// Deep-copy `value` so every string, array and object is owned by
/// `allocator`.  A `.number_string` becomes a `.float` (or a `.string` if
/// it is not a number).
pub fn clone(
    allocator: std.mem.Allocator,
    value: std.json.Value,
) std.mem.Allocator.Error!std.json.Value
{
    return switch (value) {
        .null, .bool, .integer, .float => value,
        .number_string => |s| (
            if (std.fmt.parseFloat(f64, s))
                |float|
                .{ .float = float }
            else |_|
                .{ .string = try allocator.dupe(u8, s) }
        ),
        .string => |s| .{ .string = try allocator.dupe(u8, s) },
        .array => |arr| arr_blk: {
            var result = try std.json.Array.initCapacity(
                allocator,
                arr.items.len,
            );
            errdefer deinit(allocator, .{ .array = result });
            for (arr.items)
                |item|
            {
                result.appendAssumeCapacity(try clone(allocator, item));
            }
            break :arr_blk .{ .array = result };
        },
        .object => |obj| obj_blk: {
            var result: std.json.ObjectMap = .empty;
            errdefer deinit(allocator, .{ .object = result });
            try result.ensureTotalCapacity(allocator, obj.count());
            var iter = obj.iterator();
            while (iter.next())
                |entry|
            {
                const key = try allocator.dupe(u8, entry.key_ptr.*);
                errdefer allocator.free(key);
                const item = try clone(allocator, entry.value_ptr.*);
                result.putAssumeCapacity(key, item);
            }
            break :obj_blk .{ .object = result };
        },
    };
}

/// Free metadata built by `clone` or with the same allocator throughout.
pub fn deinit(
    allocator: std.mem.Allocator,
    value: std.json.Value,
) void
{
    switch (value) {
        .null, .bool, .integer, .float => {},
        .number_string, .string => |s| allocator.free(s),
        .array => |arr| {
            for (arr.items)
                |item|
            {
                deinit(allocator, item);
            }
            var mutable = arr;
            mutable.deinit();
        },
        .object => |obj| {
            var iter = obj.iterator();
            while (iter.next())
                |entry|
            {
                allocator.free(entry.key_ptr.*);
                deinit(allocator, entry.value_ptr.*);
            }
            var mutable = obj;
            mutable.deinit(allocator);
        },
    }
}

/// Content hash key of a metadata value: its 64-bit Wyhash as 16
/// lowercase hex characters.  Files store metadata once per key.
///
/// The hash is fed from the value tree (a type tag, then the payload;
/// strings and keys length-prefixed), so equal values give equal keys
/// whatever their size, and object key order counts.
pub fn hash_key(
    value: std.json.Value,
) [16]u8
{
    var hasher = std.hash.Wyhash.init(0);
    hash_value(&hasher, value);

    var result: [16]u8 = undefined;
    _ = (
        std.fmt.bufPrint(&result, "{x:0>16}", .{hasher.final()})
        catch unreachable
    );
    return result;
}

fn hash_value(
    hasher: *std.hash.Wyhash,
    value: std.json.Value,
) void
{
    hasher.update(&.{@intFromEnum(value)});
    switch (value) {
        .null => {},
        .bool => |b| hasher.update(&.{@intFromBool(b)}),
        .integer => |i| hasher.update(std.mem.asBytes(&i)),
        .float => |f| hasher.update(std.mem.asBytes(&f)),
        .number_string, .string => |str| hash_bytes(hasher, str),
        .array => |arr| {
            hasher.update(std.mem.asBytes(&arr.items.len));
            for (arr.items)
                |item|
            {
                hash_value(hasher, item);
            }
        },
        .object => |obj| {
            const count = obj.count();
            hasher.update(std.mem.asBytes(&count));
            var iter = obj.iterator();
            while (iter.next())
                |entry|
            {
                hash_bytes(hasher, entry.key_ptr.*);
                hash_value(hasher, entry.value_ptr.*);
            }
        },
    }
}

fn hash_bytes(
    hasher: *std.hash.Wyhash,
    bytes: []const u8,
) void
{
    hasher.update(std.mem.asBytes(&bytes.len));
    hasher.update(bytes);
}

test "json_metadata: clone is independent of the source and deinit frees it"
{
    const allocator = std.testing.allocator;

    var arena = std.heap.ArenaAllocator.init(allocator);
    const parsed = (
        try std.json.parseFromSliceLeaky(
            std.json.Value,
            arena.allocator(),
            \\{"scene": "001", "takes": [1, 2.5, null, true], "nested": {"a": "b"}}
            ,
            .{},
        )
    );

    const copy = try clone(allocator, parsed);
    defer deinit(allocator, copy);

    // The source is gone; the copy must still be intact.
    arena.deinit();

    try std.testing.expectEqualStrings(
        "001",
        copy.object.get("scene").?.string,
    );
    try std.testing.expectEqual(
        @as(usize, 4),
        copy.object.get("takes").?.array.items.len,
    );
    try std.testing.expectEqualStrings(
        "b",
        copy.object.get("nested").?.object.get("a").?.string,
    );
}

test "json_metadata: hash_key distinguishes content, not representation"
{
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const parse = struct {
        fn f(
            a: std.mem.Allocator,
            text: []const u8,
        ) !std.json.Value
        {
            return try std.json.parseFromSliceLeaky(
                std.json.Value,
                a,
                text,
                .{},
            );
        }
    }.f;

    const a = try parse(allocator, "{\"k\": [1, \"x\", 2.5, null, true]}");
    const same = try parse(allocator, "{ \"k\" : [1,\"x\",2.5,null,true] }");
    const string_one = try parse(
        allocator,
        "{\"k\": [\"1\", \"x\", 2.5, null, true]}",
    );
    const split = try parse(allocator, "{\"ab\": \"c\"}");
    const shifted = try parse(allocator, "{\"a\": \"bc\"}");

    try std.testing.expectEqualStrings(&hash_key(a), &hash_key(same));
    try std.testing.expect(
        !std.mem.eql(u8, &hash_key(a), &hash_key(string_one)),
    );
    try std.testing.expect(
        !std.mem.eql(u8, &hash_key(split), &hash_key(shifted)),
    );
}
