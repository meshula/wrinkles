//! Reflection helpers shared by the serialization code.

const std = @import("std");

const json_metadata = @import("../json_metadata.zig");

/// Deep-copy a value of type `T` (a schema or serializable tree) so the copy
/// owns all of its memory (every slice, string, pointer and metadata value
/// is duplicated) and can be freed with its `deinit` independently of
/// `value`.
///
/// Works by reflection, so new fields on serializable types are copied
/// automatically.  On OutOfMemory the partial copy is leaked.
pub fn deep_clone(
    comptime T: type,
    allocator: std.mem.Allocator,
    value: T,
) error{OutOfMemory}!T
{
    if (T == std.json.Value)
    {
        return try json_metadata.clone(allocator, value);
    }
    if (T == std.json.ObjectMap)
    {
        return (try json_metadata.clone(allocator, .{ .object = value })).object;
    }

    switch (@typeInfo(T)) {
        .int, .float, .bool, .@"enum", .void, .comptime_int, .comptime_float => {
            return value;
        },
        .optional => |info| {
            const inner = value orelse return null;
            return try deep_clone(info.child, allocator, inner);
        },
        .array => |info| {
            var result: T = undefined;
            for (value, 0..)
                |item, i|
            {
                result[i] = try deep_clone(info.child, allocator, item);
            }
            return result;
        },
        .pointer => |info|
            switch (info.size) {
                .one => {
                    const result = try allocator.create(info.child);
                    result.* = try deep_clone(info.child, allocator, value.*);
                    return result;
                },
                .slice => {
                    const result = try allocator.alloc(info.child, value.len);
                    for (value, 0..)
                        |item, i|
                    {
                        result[i] = try deep_clone(
                            info.child,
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
                @field(result, name) = try deep_clone(
                    FieldType,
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
                        try deep_clone(@TypeOf(payload), allocator, payload),
                    );
                },
            }
        },
        else =>
            @compileError("deep_clone: unsupported type " ++ @typeName(T)),
    }
}
