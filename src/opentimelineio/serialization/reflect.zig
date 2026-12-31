//! Reflection helpers shared by the serialization code.

const std = @import("std");

const json_metadata = @import("../json_metadata.zig");

/// How `deep_clone_with` treats metadata (`std.json.Value`) values.
pub const JsonMode = enum {
    /// Copy them (`json_metadata.clone`).
    copy,
    /// Keep them as they are: they are already owned by the destination
    /// allocator, and ownership moves to the copy.
    move,
};

/// Deep-copy a value of type `T` (e.g. a schema tree) so the copy
/// owns all of its memory (every slice, string, pointer and metadata value
/// is duplicated) and can be freed with its `deinit` independently of
/// `value`.
///
/// Works by reflection, so new fields on schema types are copied
/// automatically.  On OutOfMemory the partial copy is leaked.
pub fn deep_clone(
    comptime T: type,
    allocator: std.mem.Allocator,
    value: T,
) error{OutOfMemory}!T
{
    return try deep_clone_with(T, .copy, allocator, value);
}

/// `deep_clone`, with metadata copied or moved (see `JsonMode`).
pub fn deep_clone_with(
    comptime T: type,
    comptime json_mode: JsonMode,
    allocator: std.mem.Allocator,
    value: T,
) error{OutOfMemory}!T
{
    if (
        T == std.json.Value
        or T == std.json.ObjectMap
    )
    {
        if (json_mode == .move)
        {
            return value;
        }
        if (T == std.json.Value)
        {
            return try json_metadata.clone(allocator, value);
        }
        return (
            (try json_metadata.clone(allocator, .{ .object = value })).object
        );
    }

    switch (@typeInfo(T)) {
        .int,
        .float,
        .bool,
        .@"enum",
        .void,
        .comptime_int,
        .comptime_float,
        => {
            return value;
        },
        .optional => |info| {
            const inner = value orelse return null;
            return try deep_clone_with(
                info.child,
                json_mode,
                allocator,
                inner,
            );
        },
        .array => |info| {
            var result: T = undefined;
            for (value, 0..)
                |item, i|
            {
                result[i] = try deep_clone_with(
                    info.child,
                    json_mode,
                    allocator,
                    item,
                );
            }
            return result;
        },
        .pointer => |info|
            switch (info.size) {
                .one => {
                    const result = try allocator.create(info.child);
                    result.* = try deep_clone_with(
                        info.child,
                        json_mode,
                        allocator,
                        value.*,
                    );
                    return result;
                },
                .slice => {
                    const result = try allocator.alloc(info.child, value.len);
                    for (value, 0..)
                        |item, i|
                    {
                        result[i] = try deep_clone_with(
                            info.child,
                            json_mode,
                            allocator,
                            item,
                        );
                    }
                    return result;
                },
                else =>
                    @compileError(
                        "deep_clone: unsupported pointer type "
                        ++ @typeName(T),
                    ),
            },
        .@"struct" => |info| {
            var result: T = undefined;
            inline for (info.field_names, info.field_types, info.field_attrs)
                |name, FieldType, attrs|
            {
                if (comptime attrs.@"comptime")
                {
                    continue;
                }
                @field(result, name) = try deep_clone_with(
                    FieldType,
                    json_mode,
                    allocator,
                    @field(value, name),
                );
            }
            return result;
        },
        .@"union" => {
            switch (value) {
                inline else => |payload, tag| {
                    return @unionInit(
                        T,
                        @tagName(tag),
                        try deep_clone_with(
                            @TypeOf(payload),
                            json_mode,
                            allocator,
                            payload,
                        ),
                    );
                },
            }
        },
        else =>
            @compileError("deep_clone: unsupported type " ++ @typeName(T)),
    }
}

/// True if a value of type `T` can contain metadata (`std.json.Value` /
/// `std.json.ObjectMap`).
pub fn contains_json(
    comptime T: type,
) bool
{
    return comptime contains_json_visiting(T, &.{});
}

fn contains_json_visiting(
    comptime T: type,
    comptime visited: []const type,
) bool
{
    if (
        T == std.json.Value
        or T == std.json.ObjectMap
    )
    {
        return true;
    }
    for (visited)
        |seen|
    {
        if (seen == T)
        {
            return false;
        }
    }
    const next = visited ++ &[_]type{T};
    return switch (@typeInfo(T)) {
        .optional => |info| contains_json_visiting(info.child, next),
        .array => |info| contains_json_visiting(info.child, next),
        .pointer => |info| contains_json_visiting(info.child, next),
        .@"struct" => |info| struct_blk: {
            for (info.field_types, info.field_attrs)
                |FieldType, attrs|
            {
                if (
                    !attrs.@"comptime"
                    and contains_json_visiting(FieldType, next)
                )
                {
                    break :struct_blk true;
                }
            }
            break :struct_blk false;
        },
        .@"union" => |info| union_blk: {
            for (info.field_types)
                |FieldType|
            {
                if (contains_json_visiting(FieldType, next))
                {
                    break :union_blk true;
                }
            }
            break :union_blk false;
        },
        else => false,
    };
}

/// Free every metadata value inside `value` (a partly built tree whose
/// other memory lives in a scratch arena).  A no-op for types that cannot
/// contain metadata.
pub fn free_json(
    comptime T: type,
    allocator: std.mem.Allocator,
    value: T,
) void
{
    if (comptime !contains_json(T))
    {
        return;
    }
    if (T == std.json.Value)
    {
        return json_metadata.deinit(allocator, value);
    }
    if (T == std.json.ObjectMap)
    {
        return json_metadata.deinit(allocator, .{ .object = value });
    }
    switch (@typeInfo(T)) {
        .optional => |info| {
            if (value)
                |inner|
            {
                free_json(info.child, allocator, inner);
            }
        },
        .array => |info| {
            for (value)
                |item|
            {
                free_json(info.child, allocator, item);
            }
        },
        .pointer => |info|
            switch (info.size) {
                .one => free_json(info.child, allocator, value.*),
                .slice => {
                    for (value)
                        |item|
                    {
                        free_json(info.child, allocator, item);
                    }
                },
                else => {},
            },
        .@"struct" => |info| {
            inline for (info.field_names, info.field_types, info.field_attrs)
                |name, FieldType, attrs|
            {
                if (comptime !attrs.@"comptime")
                {
                    free_json(FieldType, allocator, @field(value, name));
                }
            }
        },
        .@"union" => {
            switch (value) {
                inline else => |payload| {
                    free_json(@TypeOf(payload), allocator, payload);
                },
            }
        },
        else => {},
    }
}

test "reflect: free_json frees only metadata, moving keeps it"
{
    const allocator = std.testing.allocator;

    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const scratch = arena.allocator();

    const Node = struct {
        name: []const u8,
        maybe_meta: ?std.json.Value,
        children: []const *const @This(),
    };
    comptime std.debug.assert(contains_json(Node));
    comptime std.debug.assert(!contains_json(struct { a: []const u8 }));

    // metadata in `allocator`, structure in the scratch arena
    var meta: std.json.ObjectMap = .empty;
    try meta.put(allocator, try allocator.dupe(u8, "k"), .{ .integer = 1 });
    const leaf = try scratch.create(Node);
    leaf.* = .{
        .name = "leaf",
        .maybe_meta = .{ .object = meta },
        .children = &.{},
    };
    const root: Node = .{
        .name = "root",
        .maybe_meta = null,
        .children = try scratch.dupe(*const Node, &.{leaf}),
    };

    // moved into a copy: the copy owns the metadata
    const copy = try deep_clone_with(Node, .move, scratch, root);
    try std.testing.expectEqual(
        1,
        copy.children[0].maybe_meta.?.object.get("k").?.integer,
    );
    free_json(Node, allocator, copy);
}
