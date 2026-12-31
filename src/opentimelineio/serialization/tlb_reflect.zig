//! TLB reflect: a reflection-based binary writer/reader for the TLB format,
//! the counterpart of `tla_text` (same `rules` interface, same file views).
//!
//! Values are (de)serialized by comptime dispatch on their type, on top of
//! the primitives in `tlb_wire.zig`:
//!
//! - bool, integers, enums: varints (signed integers zigzag; an enum is the
//!   index of its tag in declaration order)
//! - floats: 8 bytes (`f64`)
//! - strings (`[]const u8`): varint length, then the bytes
//! - lists (slices): varint count, then the items; arrays: the items
//! - optionals (outside struct fields): 0 or 1, then the value
//! - unions: the index of the tag, then the payload (none for `void`)
//! - structs: a length-prefixed block of (key, value) pairs, one per field
//!   that is set and not at its default (see `omit_defaults` in the rules)
//! - metadata (`std.json.Value`): a tagged tree
//!
//! A struct field's key is `index << 2 | wire type`, where the index is the
//! field's position in the declaration (the layout is append-only: see the
//! golden layout test) and the wire type (varint, fixed 8 bytes or
//! length-delimited) lets a reader skip a field it does not know, so a
//! newer writer's extra fields do not break an older reader.  A length-
//! delimited field is a varint length followed by that many bytes (strings
//! and structs already begin with their length; lists, arrays, unions and
//! metadata are wrapped in a block).
//!
//! `write_with` writes into a growing buffer and patches block lengths
//! afterwards (see `tlb_wire.begin_block`).  `parse_with` treats its input
//! as hostile: lengths, counts and nesting are bounded (see
//! `tlb_wire.Reader`).  Parsed strings are slices of the input, lists are
//! allocated with the parse allocator without being freed piecewise: use an
//! arena, and keep the input alive while using the result.
//!
//! A rules value may declare `json_allocator()`: metadata is then allocated
//! with it (strings copied out of the input), so it can outlive the parse
//! allocator, and a failed parse frees the metadata it built.

const std = @import("std");

const wire = @import("tlb_wire.zig");
const reflect = @import("reflect.zig");
const tla_text = @import("tla_text.zig");

/// Parses any metadata value and discards it, without allocating.
pub const SkippedValue = tla_text.SkippedValue;

/// The identity rules (see `tla_text.NoRules`).
pub const NoRules = tla_text.NoRules;

/// Errors a `rules` conversion (`to_file` / `from_file`) may return.
pub const ConversionError = tla_text.ConversionError;

pub const WriteError = (
    std.Io.Writer.Error
    || ConversionError
    || error{InvalidMetadataValue}
);

pub const ParseError = (
    wire.ReadError
    || ConversionError
    || error{
        /// A value is out of range for its type, or a field has the wrong
        /// wire type.
        InvalidValue,
        /// An enum or union tag that does not exist.
        InvalidTag,
        MissingField,
        DuplicateField,
        InvalidMetadataValue,
    }
);

/// The most entries of a metadata array or object reserved before they are
/// parsed (a count in the file is only bounded by the input size).
const MAX_RESERVED_ITEMS: usize = 1024;

/// How a struct field's value is delimited (the low two bits of its key).
const WireType = enum(u2) {
    varint = 0,
    fixed64 = 1,
    bytes = 2,
};

/// Tags of metadata values.
const JsonTag = enum(u8) {
    null_value = 0,
    false_value = 1,
    true_value = 2,
    integer = 3,
    float = 4,
    string = 5,
    array = 6,
    object = 7,
};

/// The rules type behind a rules value (or pointer to one).
fn RulesType(
    comptime R: type,
) type
{
    return switch (@typeInfo(R)) {
        .pointer => |ptr| ptr.child,
        else => R,
    };
}

fn is_json(
    comptime T: type,
) bool
{
    return (
        T == std.json.Value
        or T == std.json.ObjectMap
    );
}

/// `T` without its optional wrapper.
fn Unwrapped(
    comptime T: type,
) type
{
    return switch (@typeInfo(T)) {
        .optional => |info| info.child,
        else => T,
    };
}

/// How a field of (file) type `T` is delimited.
fn wire_type(
    comptime T: type,
) WireType
{
    if (
        T == SkippedValue
        or is_json(T)
    )
    {
        return .bytes;
    }
    return switch (@typeInfo(T)) {
        .bool, .int, .@"enum" => .varint,
        .float => .fixed64,
        .pointer => |ptr| (
            if (ptr.size == .one) @compileError(
                "pointer field: "
                ++ @typeName(T)
                ++ " (the pointee's file view is not considered)",
            )
            else .bytes
        ),
        else => .bytes,
    };
}

/// True if the plain encoding of `T` already starts with its byte length
/// (strings and structs), so a length-delimited field needs no wrapper.
fn is_prefixed(
    comptime T: type,
) bool
{
    if (
        T == SkippedValue
        or is_json(T)
    )
    {
        return false;
    }
    return switch (@typeInfo(T)) {
        .@"struct" => true,
        .pointer => |ptr|
            switch (ptr.size) {
                .slice => ptr.child == u8,
                else => false,
            },
        else => false,
    };
}

// ----------------------------------------------------------------------------
// Writer
// ----------------------------------------------------------------------------

/// Write `value` (with `rules`; see `tla_text.NoRules`) to the end of `out`.
pub fn write_with(
    out: *std.Io.Writer.Allocating,
    value: anytype,
    rules: anytype,
) WriteError!void
{
    try write_value(out, value, rules);
}

fn write_value(
    out: *std.Io.Writer.Allocating,
    value: anytype,
    rules: anytype,
) WriteError!void
{
    const T = @TypeOf(value);
    const Rules = RulesType(@TypeOf(rules));
    if (Rules.File(T) != T)
    {
        return write_value(out, try rules.to_file(T, value), rules);
    }
    const writer = &out.writer;

    if (T == std.json.Value)
    {
        return write_json(writer, value);
    }
    if (T == std.json.ObjectMap)
    {
        return write_json(writer, .{ .object = value });
    }
    if (T == SkippedValue)
    {
        @compileError("SkippedValue can only be parsed");
    }

    switch (@typeInfo(T)) {
        .bool => try wire.write_varint(writer, @intFromBool(value)),
        .int => |info| {
            if (info.bits > 64)
            {
                @compileError("unsupported integer: " ++ @typeName(T));
            }
            switch (info.signedness) {
                .unsigned => try wire.write_varint(writer, value),
                .signed => try wire.write_zigzag(writer, value),
            }
        },
        .float => try wire.write_f64(writer, value),
        .@"enum" => |info| {
            inline for (info.field_names, 0..)
                |name, index|
            {
                if (value == @field(T, name))
                {
                    return try wire.write_varint(writer, index);
                }
            }
            unreachable;
        },
        .optional => {
            if (value)
                |inner|
            {
                try wire.write_varint(writer, 1);
                try write_value(out, inner, rules);
            }
            else
            {
                try wire.write_varint(writer, 0);
            }
        },
        .pointer => |ptr|
            switch (ptr.size) {
                .slice => {
                    if (ptr.child == u8)
                    {
                        try wire.write_bytes(writer, value);
                    }
                    else
                    {
                        try wire.write_varint(writer, value.len);
                        for (value)
                            |item|
                        {
                            try write_value(out, item, rules);
                        }
                    }
                },
                .one => try write_value(out, value.*, rules),
                else =>
                    @compileError("unsupported pointer: " ++ @typeName(T)),
            },
        .array => {
            for (value)
                |item|
            {
                try write_value(out, item, rules);
            }
        },
        .@"struct" => try write_struct(out, value, rules),
        .@"union" => |info| {
            if (info.tag_type == null)
            {
                @compileError("untagged union: " ++ @typeName(T));
            }
            switch (value) {
                inline else => |payload, tag| {
                    try wire.write_varint(
                        writer,
                        comptime tag_index(T, tag),
                    );
                    if (@TypeOf(payload) != void)
                    {
                        try write_value(out, payload, rules);
                    }
                },
            }
        },
        else => @compileError("unsupported type: " ++ @typeName(T)),
    }
}

/// Position of `tag` in the declaration of union `T`.
fn tag_index(
    comptime T: type,
    comptime tag: anytype,
) usize
{
    const names = @typeInfo(T).@"union".field_names;
    inline for (names, 0..)
        |name, index|
    {
        if (comptime std.mem.eql(u8, name, @tagName(tag)))
        {
            return index;
        }
    }
    unreachable;
}

/// An optional field is omitted when null, so a non-null default would
/// bring it back as non-null: refuse such a declaration at compile time.
fn check_optional_default(
    comptime FieldType: type,
    comptime maybe_default: anytype,
) void
{
    if (@typeInfo(FieldType) == .optional)
    {
        if (maybe_default)
            |default|
        {
            if (default != null)
            {
                @compileError(
                    "optional field with a non-null default: "
                    ++ @typeName(FieldType),
                );
            }
        }
    }
}

/// The fields of `value` that are set and not at their default, each as
/// its key and value, in a block.
fn write_struct(
    out: *std.Io.Writer.Allocating,
    value: anytype,
    rules: anytype,
) WriteError!void
{
    const Rules = RulesType(@TypeOf(rules));
    const info = @typeInfo(@TypeOf(value)).@"struct";
    const start = try wire.begin_block(out);
    inline for (info.field_names, info.field_types, info.field_attrs, 0..)
        |name, FieldType, attrs, index|
    {
        comptime check_optional_default(
            FieldType,
            attrs.defaultValue(FieldType),
        );
        const field_value = @field(value, name);
        const is_null = switch (@typeInfo(FieldType)) {
            .optional => field_value == null,
            else => false,
        };
        const at_default = (
            Rules.omit_defaults
            and (
                if (comptime attrs.defaultValue(FieldType))
                    |default|
                    tla_text.is_default(field_value, default)
                else
                    false
            )
        );
        if (
            !is_null
            and !at_default
        )
        {
            const Inner = Unwrapped(FieldType);
            const kind = comptime wire_type(Rules.File(Inner));
            const key: u64 = ((@as(u64, index) << 2) | @intFromEnum(kind));
            try wire.write_varint(&out.writer, key);
            try write_field(
                out,
                if (comptime @typeInfo(FieldType) == .optional) field_value.?
                else field_value,
                rules,
            );
        }
    }
    try wire.end_block(out, start);
}

/// A struct field's value: as it is, or wrapped in a block if it is
/// length-delimited without a length of its own.
fn write_field(
    out: *std.Io.Writer.Allocating,
    value: anytype,
    rules: anytype,
) WriteError!void
{
    const T = @TypeOf(value);
    const Rules = RulesType(@TypeOf(rules));
    if (Rules.File(T) != T)
    {
        return write_field(out, try rules.to_file(T, value), rules);
    }
    if (
        comptime (
            wire_type(T) == .bytes
            and !is_prefixed(T)
        )
    )
    {
        const start = try wire.begin_block(out);
        try write_value(out, value, rules);
        try wire.end_block(out, start);
    }
    else
    {
        try write_value(out, value, rules);
    }
}

fn write_json(
    writer: *std.Io.Writer,
    value: std.json.Value,
) WriteError!void
{
    switch (value) {
        .null =>
            try wire.write_varint(writer, @intFromEnum(JsonTag.null_value)),
        .bool => |b|
            try wire.write_varint(
                writer,
                @intFromEnum(
                    if (b) JsonTag.true_value else JsonTag.false_value,
                ),
            ),
        .integer => |i| {
            try wire.write_varint(writer, @intFromEnum(JsonTag.integer));
            try wire.write_zigzag(writer, i);
        },
        .float => |f| {
            try wire.write_varint(writer, @intFromEnum(JsonTag.float));
            try wire.write_f64(writer, f);
        },
        .number_string => return error.InvalidMetadataValue,
        .string => |s| {
            try wire.write_varint(writer, @intFromEnum(JsonTag.string));
            try wire.write_bytes(writer, s);
        },
        .array => |arr| {
            try wire.write_varint(writer, @intFromEnum(JsonTag.array));
            try wire.write_varint(writer, arr.items.len);
            for (arr.items)
                |item|
            {
                try write_json(writer, item);
            }
        },
        .object => |obj| {
            try wire.write_varint(writer, @intFromEnum(JsonTag.object));
            try wire.write_varint(writer, obj.count());
            var iter = obj.iterator();
            while (iter.next())
                |entry|
            {
                try wire.write_bytes(writer, entry.key_ptr.*);
                try write_json(writer, entry.value_ptr.*);
            }
        },
    }
}

// ----------------------------------------------------------------------------
// Parser
// ----------------------------------------------------------------------------

/// Parse `data` as a `T`.  The result may borrow strings from `data`, and
/// its lists are allocated with `allocator` without being freed piecewise:
/// use an arena.
pub fn parse_with(
    comptime T: type,
    allocator: std.mem.Allocator,
    data: []const u8,
    rules: anytype,
) ParseError!T
{
    const Rules = RulesType(@TypeOf(rules));
    var parser: Parser = .{
        .allocator = allocator,
        .maybe_json_allocator = (
            if (@hasDecl(Rules, "json_allocator")) rules.json_allocator()
            else null
        ),
    };
    var reader: wire.Reader = .init(data);
    const result = try parser.parse_value(T, &reader, rules);
    errdefer parser.free_json(T, result);
    try reader.expect_end();
    return result;
}

/// The value of the unsigned integer, bool or enum field `name` of the
/// root struct `T` in `data`, or null if the document does not set it (or
/// it has another wire type).  Skips every other field without building
/// anything, so a version number can be checked before the rest is parsed.
pub fn root_field_varint(
    comptime T: type,
    data: []const u8,
    comptime name: []const u8,
) ParseError!?u64
{
    const index = comptime field_index(T, name);
    var reader: wire.Reader = .init(data);
    var block = try reader.read_block();
    while (!block.at_end())
    {
        const key = try block.read_varint();
        const kind = key & 3;
        if (key >> 2 == index)
        {
            if (kind != @intFromEnum(WireType.varint))
            {
                return null;
            }
            return try block.read_varint();
        }
        try skip_field(&block, kind);
    }
    return null;
}

/// Position of field `name` in the declaration of struct `T`.
fn field_index(
    comptime T: type,
    comptime name: []const u8,
) usize
{
    const names = @typeInfo(T).@"struct".field_names;
    inline for (names, 0..)
        |field_name, index|
    {
        if (comptime std.mem.eql(u8, field_name, name))
        {
            return index;
        }
    }
    @compileError("no field " ++ name ++ " in " ++ @typeName(T));
}

/// Skip the value of a struct field of wire type `kind` that this reader
/// does not know.
fn skip_field(
    reader: *wire.Reader,
    kind: u64,
) ParseError!void
{
    switch (kind) {
        @intFromEnum(WireType.varint) => _ = try reader.read_varint(),
        @intFromEnum(WireType.fixed64) => _ = try reader.take(8),
        @intFromEnum(WireType.bytes) => _ = try reader.read_bytes(),
        else => return error.InvalidValue,
    }
}

const Parser = struct {
    allocator: std.mem.Allocator,
    /// If set, metadata is allocated with it (strings copied) and freed by
    /// a failing parse.
    maybe_json_allocator: ?std.mem.Allocator = null,

    /// Free the metadata in `value` if this parser owns metadata (for
    /// error paths).
    fn free_json(
        self: *const Parser,
        comptime T: type,
        value: T,
    ) void
    {
        if (comptime !reflect.contains_json(T))
        {
            return;
        }
        if (self.maybe_json_allocator)
            |json_allocator|
        {
            reflect.free_json(T, json_allocator, value);
        }
    }

    fn parse_value(
        self: *Parser,
        comptime T: type,
        reader: *wire.Reader,
        rules: anytype,
    ) ParseError!T
    {
        const Rules = RulesType(@TypeOf(rules));
        if (Rules.File(T) != T)
        {
            // a failing conversion leaves the view to be freed here
            const file = try self.parse_value(Rules.File(T), reader, rules);
            errdefer self.free_json(Rules.File(T), file);
            return try rules.from_file(T, file);
        }
        if (T == SkippedValue)
        {
            try skip_json(reader);
            return .{};
        }
        if (T == std.json.Value)
        {
            return try self.parse_json(reader);
        }
        if (T == std.json.ObjectMap)
        {
            const value = try self.parse_json(reader);
            if (value != .object)
            {
                self.free_json(std.json.Value, value);
                return error.InvalidMetadataValue;
            }
            return value.object;
        }

        switch (@typeInfo(T)) {
            .bool =>
                return switch (try reader.read_varint()) {
                    0 => false,
                    1 => true,
                    else => error.InvalidValue,
                },
            .int => |info| {
                if (info.bits > 64)
                {
                    @compileError("unsupported integer: " ++ @typeName(T));
                }
                return switch (info.signedness) {
                    .unsigned =>
                        std.math.cast(
                            T,
                            try reader.read_varint(),
                        ) orelse error.InvalidValue,
                    .signed =>
                        std.math.cast(
                            T,
                            try reader.read_zigzag(),
                        ) orelse error.InvalidValue,
                };
            },
            .float => return @as(T, @floatCast(try reader.read_f64())),
            .@"enum" => |info| {
                const index = try reader.read_varint();
                inline for (info.field_names, 0..)
                    |name, field_index_|
                {
                    if (index == field_index_)
                    {
                        return @field(T, name);
                    }
                }
                return error.InvalidTag;
            },
            .optional => |opt| {
                return switch (try reader.read_varint()) {
                    0 => null,
                    1 => try self.parse_value(opt.child, reader, rules),
                    else => error.InvalidValue,
                };
            },
            .@"union" => return try self.parse_union(T, reader, rules),
            .@"struct" => {
                var block = try reader.read_block();
                return try self.parse_fields(T, &block, rules);
            },
            .pointer => |ptr|
                switch (ptr.size) {
                    .slice => {
                        if (ptr.child == u8)
                        {
                            return try reader.read_bytes();
                        }
                        return try self.parse_slice(ptr.child, reader, rules);
                    },
                    .one => {
                        const result = try self.allocator.create(ptr.child);
                        result.* = try self.parse_value(
                            ptr.child,
                            reader,
                            rules,
                        );
                        return result;
                    },
                    else =>
                        @compileError("unsupported pointer: " ++ @typeName(T)),
                },
            .array => |arr| {
                var result: T = undefined;
                var done: usize = 0;
                errdefer self.free_json([]arr.child, result[0..done]);
                for (&result)
                    |*slot|
                {
                    slot.* = try self.parse_value(arr.child, reader, rules);
                    done += 1;
                }
                return result;
            },
            else => @compileError("unsupported type: " ++ @typeName(T)),
        }
    }

    fn parse_union(
        self: *Parser,
        comptime T: type,
        reader: *wire.Reader,
        rules: anytype,
    ) ParseError!T
    {
        const info = @typeInfo(T).@"union";
        const index = try reader.read_varint();
        inline for (info.field_names, info.field_types, 0..)
            |field_name, FieldType, field_index_|
        {
            if (index == field_index_)
            {
                if (FieldType == void)
                {
                    return @unionInit(T, field_name, {});
                }
                return @unionInit(
                    T,
                    field_name,
                    try self.parse_value(FieldType, reader, rules),
                );
            }
        }
        return error.InvalidTag;
    }

    /// The fields of a struct up to the end of its block.
    fn parse_fields(
        self: *Parser,
        comptime T: type,
        block: *wire.Reader,
        rules: anytype,
    ) ParseError!T
    {
        const info = @typeInfo(T).@"struct";
        var result: T = undefined;
        var seen: std.StaticBitSet(info.field_names.len) = .empty;
        errdefer
        {
            inline for (info.field_names, info.field_types, 0..)
                |field_name, FieldType, index|
            {
                if (seen.isSet(index))
                {
                    self.free_json(FieldType, @field(result, field_name));
                }
            }
        }

        while (!block.at_end())
        {
            const key = try block.read_varint();
            const kind = key & 3;
            var found = false;
            inline for (info.field_names, info.field_types, 0..)
                |field_name, FieldType, index|
            {
                if (
                    !found
                    and (key >> 2 == index)
                )
                {
                    found = true;
                    if (seen.isSet(index))
                    {
                        return error.DuplicateField;
                    }
                    const Inner = Unwrapped(FieldType);
                    const Rules = RulesType(@TypeOf(rules));
                    const expected = comptime wire_type(Rules.File(Inner));
                    if (kind != @intFromEnum(expected))
                    {
                        return error.InvalidValue;
                    }
                    @field(result, field_name) = (
                        try self.parse_field(Inner, block, rules)
                    );
                    seen.set(index);
                }
            }
            if (!found)
            {
                // a field from a newer writer
                try skip_field(block, kind);
            }
        }

        inline for (info.field_names, info.field_types, info.field_attrs, 0..)
            |field_name, FieldType, attrs, index|
        {
            if (!seen.isSet(index))
            {
                if (attrs.defaultValue(FieldType))
                    |default|
                {
                    @field(result, field_name) = default;
                }
                else if (@typeInfo(FieldType) == .optional)
                {
                    @field(result, field_name) = null;
                }
                else
                {
                    return error.MissingField;
                }
            }
        }
        return result;
    }

    /// A struct field's value (see `write_field`).
    fn parse_field(
        self: *Parser,
        comptime T: type,
        reader: *wire.Reader,
        rules: anytype,
    ) ParseError!T
    {
        const Rules = RulesType(@TypeOf(rules));
        if (Rules.File(T) != T)
        {
            const file = try self.parse_field(Rules.File(T), reader, rules);
            errdefer self.free_json(Rules.File(T), file);
            return try rules.from_file(T, file);
        }
        if (
            comptime (
                wire_type(T) == .bytes
                and !is_prefixed(T)
            )
        )
        {
            var block = try reader.read_block();
            const value = try self.parse_value(T, &block, rules);
            errdefer self.free_json(T, value);
            try block.expect_end();
            return value;
        }
        return try self.parse_value(T, reader, rules);
    }

    fn parse_slice(
        self: *Parser,
        comptime Item: type,
        reader: *wire.Reader,
        rules: anytype,
    ) ParseError![]Item
    {
        // each item takes at least one byte, so the count is bounded by the
        // input, but an item is much larger than a byte: grow the list as
        // items are parsed instead of allocating for `count` items up front
        const count = try reader.read_count(1);
        try reader.enter();
        defer reader.leave();
        var items: std.ArrayList(Item) = .empty;
        errdefer self.free_json([]Item, items.items);
        for (0..count)
            |_|
        {
            const item = try self.parse_value(Item, reader, rules);
            errdefer self.free_json(Item, item);
            try items.append(self.allocator, item);
        }
        return try items.toOwnedSlice(self.allocator);
    }

    // --- metadata (std.json.Value) -----------------------------------------

    fn parse_json(
        self: *Parser,
        reader: *wire.Reader,
    ) ParseError!std.json.Value
    {
        const owned = self.maybe_json_allocator != null;
        const allocator = self.maybe_json_allocator orelse self.allocator;

        try reader.enter();
        defer reader.leave();

        const tag = (
            std.enums.fromInt(
                JsonTag,
                try reader.read_varint(),
            )
            orelse return error.InvalidMetadataValue
        );
        switch (tag) {
            .null_value => return .null,
            .false_value => return .{ .bool = false },
            .true_value => return .{ .bool = true },
            .integer => return .{ .integer = try reader.read_zigzag() },
            .float => return .{ .float = try reader.read_f64() },
            .string =>
                return .{
                    .string = try read_string(allocator, owned, reader),
                },
            .array => {
                const count = try reader.read_count(1);
                var result: std.json.Value = .{ .array = .init(allocator) };
                errdefer self.free_json(std.json.Value, result);
                try result.array.ensureTotalCapacity(
                    @min(count, MAX_RESERVED_ITEMS),
                );
                for (0..count)
                    |_|
                {
                    const value = try self.parse_json(reader);
                    errdefer self.free_json(std.json.Value, value);
                    try result.array.append(value);
                }
                return result;
            },
            .object => {
                // each entry is at least a key length and a value tag
                const count = try reader.read_count(2);
                var result: std.json.Value = .{ .object = .empty };
                errdefer self.free_json(std.json.Value, result);
                try result.object.ensureTotalCapacity(
                    allocator,
                    @min(count, MAX_RESERVED_ITEMS),
                );
                for (0..count)
                    |_|
                {
                    const key = try read_string(allocator, owned, reader);
                    errdefer if (owned)
                    {
                        allocator.free(key);
                    };
                    if (result.object.contains(key))
                    {
                        return error.DuplicateField;
                    }
                    const value = try self.parse_json(reader);
                    errdefer self.free_json(std.json.Value, value);
                    try result.object.put(allocator, key, value);
                }
                return result;
            },
        }
    }
};

/// A string of metadata: copied with `allocator` if the metadata is owned,
/// otherwise a slice of the input.
fn read_string(
    allocator: std.mem.Allocator,
    owned: bool,
    reader: *wire.Reader,
) ParseError![]const u8
{
    const bytes = try reader.read_bytes();
    return (
        if (owned) try allocator.dupe(u8, bytes)
        else bytes
    );
}

/// Consume a metadata value without building it.
fn skip_json(
    reader: *wire.Reader,
) ParseError!void
{
    try reader.enter();
    defer reader.leave();

    const tag = (
        std.enums.fromInt(
            JsonTag,
            try reader.read_varint(),
        )
        orelse return error.InvalidMetadataValue
    );
    switch (tag) {
        .null_value, .false_value, .true_value => {},
        .integer => _ = try reader.read_zigzag(),
        .float => _ = try reader.read_f64(),
        .string => _ = try reader.read_bytes(),
        .array => {
            const count = try reader.read_count(1);
            for (0..count)
                |_|
            {
                try skip_json(reader);
            }
        },
        .object => {
            const count = try reader.read_count(2);
            for (0..count)
                |_|
            {
                _ = try reader.read_bytes();
                try skip_json(reader);
            }
        },
    }
}

// ----------------------------------------------------------------------------
// Layout
// ----------------------------------------------------------------------------

/// A text description of the binary layout of `T` (as written with the
/// rules type `Rules`) and every type reachable from it: for each struct its
/// fields with their index and wire type, for each union and enum its tags
/// in order.  The layout is append-only (indices are positions in the
/// declaration), so a test compares this against a checked-in copy to fail
/// loudly when a field is moved, removed or inserted.
pub fn layout(
    comptime T: type,
    comptime Rules: type,
) []const u8
{
    comptime {
        @setEvalBranchQuota(1_000_000);
        var seen: []const type = &.{};
        var text: []const u8 = "";
        collect_layout(T, Rules, &seen, &text);
        return text;
    }
}

fn collect_layout(
    comptime T: type,
    comptime Rules: type,
    comptime seen: *[]const type,
    comptime text: *[]const u8,
) void
{
    const E = Rules.File(T);
    if (
        E == SkippedValue
        or is_json(E)
    )
    {
        return;
    }
    switch (@typeInfo(E)) {
        .optional => |info| collect_layout(info.child, Rules, seen, text),
        .array => |info| collect_layout(info.child, Rules, seen, text),
        .pointer => |info| {
            if (info.child != u8)
            {
                collect_layout(info.child, Rules, seen, text);
            }
        },
        .@"struct" => |info| {
            if (already_seen(E, seen.*))
            {
                return;
            }
            seen.* = seen.* ++ &[_]type{E};
            text.* = text.* ++ "struct " ++ stable_name(@typeName(E)) ++ "\n";
            for (info.field_names, info.field_types, 0..)
                |name, FieldType, index|
            {
                const kind = wire_type(Rules.File(Unwrapped(FieldType)));
                text.* = (
                    text.*
                    ++ std.fmt.comptimePrint(
                        "  {d} {s} {s}\n",
                        .{ index, name, @tagName(kind) },
                    )
                );
            }
            for (info.field_types)
                |FieldType|
            {
                collect_layout(FieldType, Rules, seen, text);
            }
        },
        .@"union" => |info| {
            if (already_seen(E, seen.*))
            {
                return;
            }
            seen.* = seen.* ++ &[_]type{E};
            text.* = text.* ++ "union " ++ stable_name(@typeName(E)) ++ "\n";
            for (info.field_names, 0..)
                |name, index|
            {
                text.* = (
                    text.*
                    ++ std.fmt.comptimePrint(
                        "  {d} {s}\n",
                        .{ index, name },
                    )
                );
            }
            for (info.field_types)
                |FieldType|
            {
                collect_layout(FieldType, Rules, seen, text);
            }
        },
        .@"enum" => |info| {
            if (already_seen(E, seen.*))
            {
                return;
            }
            seen.* = seen.* ++ &[_]type{E};
            text.* = text.* ++ "enum " ++ stable_name(@typeName(E)) ++ "\n";
            for (info.field_names, 0..)
                |name, index|
            {
                text.* = (
                    text.*
                    ++ std.fmt.comptimePrint(
                        "  {d} {s}\n",
                        .{ index, name },
                    )
                );
            }
        },
        else => {},
    }
}

/// `name` without the numbers the compiler appends to anonymous types
/// (`Timeline__struct_999`), which change from build to build.
fn stable_name(
    comptime name: []const u8,
) []const u8
{
    comptime {
        @setEvalBranchQuota(100_000);
        const markers = [_][]const u8{
            "__struct_",
            "__union_",
            "__enum_",
            "__opaque_",
        };
        var result: []const u8 = "";
        var index: usize = 0;
        while (index < name.len)
        {
            var maybe_matched: ?[]const u8 = null;
            for (markers)
                |marker|
            {
                if (std.mem.startsWith(u8, name[index..], marker))
                {
                    maybe_matched = marker;
                }
            }
            if (maybe_matched)
                |marker|
            {
                result = result ++ marker;
                index += marker.len;
                while (
                    index < name.len
                    and std.ascii.isDigit(name[index])
                )
                {
                    index += 1;
                }
            }
            else
            {
                result = result ++ name[index..][0..1];
                index += 1;
            }
        }
        return result;
    }
}

fn already_seen(
    comptime T: type,
    comptime seen: []const type,
) bool
{
    for (seen)
        |other|
    {
        if (other == T)
        {
            return true;
        }
    }
    return false;
}

// ----------------------------------------------------------------------------
// Tests
// ----------------------------------------------------------------------------

const TestColor = enum { red, green, blue };

const TestShape = union(enum) {
    point,
    circle: f64,
    named: []const u8,
    pair: [2]i32,
};

const TestInner = struct {
    label: []const u8 = "",
    weight: f64 = 1.0,
};

fn TestDocWith(
    comptime Meta: type,
) type
{
    return struct {
        version: u32,
        name: []const u8 = "",
        flag: bool = false,
        count: i64 = 0,
        ratio: f64 = 0.5,
        color: TestColor = .green,
        maybe_text: ?[]const u8 = null,
        maybe_inner: ?TestInner = null,
        shapes: []const TestShape = &.{},
        inners: []const TestInner = &.{},
        maybe_span: ?[2]f64 = null,
        tags: []const []const u8 = &.{},
        levels: []const ?u8 = &.{},
        maybe_meta: ?Meta = null,
    };
}

const TestDoc = TestDocWith(std.json.ObjectMap);

fn encode(
    allocator: std.mem.Allocator,
    value: anytype,
    rules: anytype,
) ![]u8
{
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    try write_with(&out, value, rules);
    return try out.toOwnedSlice();
}

fn sample_doc(
    arena: std.mem.Allocator,
) !TestDoc
{
    var meta: std.json.ObjectMap = .empty;
    try meta.put(arena, "name", .{ .string = "alpha" });
    try meta.put(arena, "n", .{ .integer = -42 });
    try meta.put(arena, "f", .{ .float = 2.5 });
    try meta.put(arena, "nothing", .null);
    var list: std.json.Array = .init(arena);
    try list.append(.{ .bool = true });
    try list.append(.{ .integer = 1 << 40 });
    try meta.put(arena, "list", .{ .array = list });
    var nested: std.json.ObjectMap = .empty;
    try nested.put(arena, "deep", .{ .string = "" });
    try meta.put(arena, "nested", .{ .object = nested });

    return .{
        .version = 7,
        .name = "doc \xff\x00 with bytes",
        .flag = true,
        .count = -1234567,
        .ratio = std.math.inf(f64),
        .color = .blue,
        .maybe_text = "present",
        .maybe_inner = .{ .label = "in", .weight = -0.0 },
        .shapes = &.{
            .point,
            .{ .circle = 1.5 },
            .{ .named = "tri" },
            .{ .pair = .{ -1, 2 } },
        },
        .inners = &.{ .{}, .{ .label = "x" }, .{ .weight = 3 } },
        .maybe_span = .{ 1.25, 9.5 },
        .tags = &.{ "a", "", "ccc" },
        .levels = &.{ 1, null, 255 },
        .maybe_meta = meta,
    };
}

test "tlb_reflect: a document with every kind of value round-trips"
{
    const allocator = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();

    const doc = try sample_doc(arena.allocator());
    const bytes = try encode(allocator, doc, NoRules{});
    defer allocator.free(bytes);

    const parsed = try parse_with(
        TestDoc,
        arena.allocator(),
        bytes,
        NoRules{},
    );
    // the same bytes again: a stable, lossless encoding (also for NaN-like
    // and negative zero values, which `==` cannot compare)
    const again = try encode(allocator, parsed, NoRules{});
    defer allocator.free(again);
    try std.testing.expectEqualSlices(u8, bytes, again);

    try std.testing.expectEqual(@as(u32, 7), parsed.version);
    try std.testing.expectEqualStrings(doc.name, parsed.name);
    try std.testing.expectEqual(true, parsed.flag);
    try std.testing.expectEqual(@as(i64, -1234567), parsed.count);
    try std.testing.expect(std.math.isInf(parsed.ratio));
    try std.testing.expectEqual(TestColor.blue, parsed.color);
    try std.testing.expectEqualStrings("present", parsed.maybe_text.?);
    try std.testing.expectEqualStrings("in", parsed.maybe_inner.?.label);
    try std.testing.expectEqual(@as(usize, 4), parsed.shapes.len);
    try std.testing.expectEqual(@as(f64, 1.5), parsed.shapes[1].circle);
    try std.testing.expectEqualStrings("tri", parsed.shapes[2].named);
    try std.testing.expectEqual(@as(i32, -1), parsed.shapes[3].pair[0]);
    try std.testing.expectEqual(@as(usize, 3), parsed.inners.len);
    try std.testing.expectEqual(@as(f64, 9.5), parsed.maybe_span.?[1]);
    try std.testing.expectEqualStrings("ccc", parsed.tags[2]);
    try std.testing.expectEqual(@as(?u8, null), parsed.levels[1]);
    try std.testing.expectEqual(@as(?u8, 255), parsed.levels[2]);
    try std.testing.expectEqual(@as(usize, 6), parsed.maybe_meta.?.count());
    try std.testing.expectEqual(
        @as(i64, -42),
        parsed.maybe_meta.?.get("n").?.integer,
    );
}

test "tlb_reflect: defaults and nulls are omitted with omit_defaults"
{
    const allocator = std.testing.allocator;

    const Omitting = struct {
        pub const field_name = NoRules.field_name;
        pub const omit_defaults = true;
        pub const File = NoRules.File;
    };

    const minimal: TestDoc = .{ .version = 1 };
    const keep = try encode(allocator, minimal, NoRules{});
    defer allocator.free(keep);
    const omit = try encode(allocator, minimal, Omitting{});
    defer allocator.free(omit);

    // block length + (key, version) only
    try std.testing.expectEqualSlices(u8, &.{ 2, 0 << 2, 1 }, omit);
    try std.testing.expect(keep.len > omit.len);

    // the omitting bytes parse back to the same document
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const parsed = try parse_with(
        TestDoc,
        arena.allocator(),
        omit,
        Omitting{},
    );
    try std.testing.expectEqual(@as(u32, 1), parsed.version);
    try std.testing.expectEqual(TestColor.green, parsed.color);
    try std.testing.expectEqual(@as(?[]const u8, null), parsed.maybe_text);
    try std.testing.expectEqual(@as(usize, 0), parsed.shapes.len);
}

/// An older reader's view of `TestDoc`: it knows fewer fields (the same
/// leading ones, so their indices match).
const OldDoc = struct {
    version: u32,
    name: []const u8 = "",
    flag: bool = false,
    count: i64 = 0,
};

test "tlb_reflect: fields a reader does not know are skipped"
{
    const allocator = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();

    const doc = try sample_doc(arena.allocator());
    const bytes = try encode(allocator, doc, NoRules{});
    defer allocator.free(bytes);

    // varint, fixed64 and length-delimited unknown fields are all skipped
    const old = try parse_with(
        OldDoc,
        arena.allocator(),
        bytes,
        NoRules{},
    );
    try std.testing.expectEqual(@as(u32, 7), old.version);
    try std.testing.expectEqual(@as(i64, -1234567), old.count);
    try std.testing.expectEqualStrings(doc.name, old.name);
}

test "tlb_reflect: a missing required field is an error"
{
    const allocator = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();

    // an empty struct block
    try std.testing.expectError(
        error.MissingField,
        parse_with(TestDoc, arena.allocator(), &.{0}, NoRules{}),
    );
}

test "tlb_reflect: a duplicate field and a wrong wire type are errors"
{
    const allocator = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();

    // version (index 0, varint) twice
    try std.testing.expectError(
        error.DuplicateField,
        parse_with(
            TestDoc,
            arena.allocator(),
            &.{ 4, 0, 1, 0, 2 },
            NoRules{},
        ),
    );
    // version with the fixed64 wire type
    try std.testing.expectError(
        error.InvalidValue,
        parse_with(
            TestDoc,
            arena.allocator(),
            &.{ 9, 1, 0, 0, 0, 0, 0, 0, 0, 0 },
            NoRules{},
        ),
    );
    // an unknown wire type (3)
    try std.testing.expectError(
        error.InvalidValue,
        parse_with(
            TestDoc,
            arena.allocator(),
            &.{ 2, 20 << 2 | 3, 0 },
            NoRules{},
        ),
    );
}

test "tlb_reflect: out of range values and bad tags are errors"
{
    const allocator = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();

    // version = 2^32 does not fit a u32
    try std.testing.expectError(
        error.InvalidValue,
        parse_with(
            TestDoc,
            arena.allocator(),
            &.{ 6, 0, 0x80, 0x80, 0x80, 0x80, 0x10 },
            NoRules{},
        ),
    );
    // color (index 5) = 3, a tag that does not exist
    try std.testing.expectError(
        error.InvalidTag,
        parse_with(
            TestDoc,
            arena.allocator(),
            &.{ 4, 0, 1, 5 << 2, 3 },
            NoRules{},
        ),
    );
    // a bool that is 2
    try std.testing.expectError(
        error.InvalidValue,
        parse_with(
            TestDoc,
            arena.allocator(),
            &.{ 4, 0, 1, 2 << 2, 2 },
            NoRules{},
        ),
    );
}

test "tlb_reflect: root_field_varint finds a field without parsing"
{
    const allocator = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();

    const doc = try sample_doc(arena.allocator());
    const bytes = try encode(allocator, doc, NoRules{});
    defer allocator.free(bytes);

    try std.testing.expectEqual(
        @as(?u64, 7),
        try root_field_varint(TestDoc, bytes, "version"),
    );
    try std.testing.expectEqual(
        @as(?u64, 1),
        try root_field_varint(TestDoc, bytes, "flag"),
    );
    // not a varint field
    try std.testing.expectEqual(
        @as(?u64, null),
        try root_field_varint(TestDoc, bytes, "name"),
    );

    const minimal = try encode(allocator, TestDoc{ .version = 1 }, NoRules{});
    defer allocator.free(minimal);
    try std.testing.expect(
        std.meta.isError(
            root_field_varint(TestDoc, minimal[0..minimal.len - 1], "color"),
        ),
    );
}

/// File views, as the TLA rules have them: an ordinate-like wrapper is a
/// plain `f64`, and a pair a two item array.
const TestOrdinate = struct { v: f64 };

const ViewDoc = struct {
    at: TestOrdinate,
    many: []const TestOrdinate = &.{},
};

const ViewRules = struct {
    pub const field_name = NoRules.field_name;
    pub const omit_defaults = true;

    /// Use f64 as the binary representation of the test ordinate.
    pub fn File(
        comptime T: type,
    ) type
    {
        return switch (T) {
            TestOrdinate => f64,
            else => T,
        };
    }

    /// Extract the scalar stored in a test ordinate for binary encoding.
    pub fn to_file(
        _: ViewRules,
        comptime T: type,
        value: T,
    ) ConversionError!File(T)
    {
        return switch (T) {
            TestOrdinate => value.v,
            else => unreachable,
        };
    }

    /// Wrap a decoded scalar in the test ordinate type.
    pub fn from_file(
        _: ViewRules,
        comptime T: type,
        file: File(T),
    ) ConversionError!T
    {
        return switch (T) {
            TestOrdinate => .{ .v = file },
            else => unreachable,
        };
    }
};

test "tlb_reflect: file views convert on the way out and in"
{
    const allocator = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();

    const doc: ViewDoc = .{
        .at = .{ .v = 12.5 },
        .many = &.{ .{ .v = 1 }, .{ .v = 2 } },
    };
    const bytes = try encode(allocator, doc, ViewRules{});
    defer allocator.free(bytes);

    // `at` is written as 8 bytes of f64 (fixed64), not as a struct block
    try std.testing.expectEqual(@as(u8, 1), bytes[1]);

    const parsed = try parse_with(
        ViewDoc,
        arena.allocator(),
        bytes,
        ViewRules{},
    );
    try std.testing.expectEqual(@as(f64, 12.5), parsed.at.v);
    try std.testing.expectEqual(@as(f64, 2), parsed.many[1].v);
}

test "tlb_reflect: SkippedValue consumes metadata without building it"
{
    const allocator = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();

    const doc = try sample_doc(arena.allocator());
    const bytes = try encode(allocator, doc, NoRules{});
    defer allocator.free(bytes);

    // `meta` is field 13 of TestDoc: a view that keeps the fields before
    // it and skips the metadata
    const Full = TestDocWith(SkippedValue);
    const parsed = try parse_with(
        Full,
        arena.allocator(),
        bytes,
        NoRules{},
    );
    try std.testing.expect(parsed.maybe_meta != null);
    try std.testing.expectEqual(@as(u32, 7), parsed.version);
}

test "tlb_reflect: every truncation and byte flip fails cleanly"
{
    const allocator = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();

    const doc = try sample_doc(arena.allocator());
    const bytes = try encode(allocator, doc, NoRules{});
    defer allocator.free(bytes);

    // truncations: a prefix is never a complete document
    for (0..bytes.len)
        |len|
    {
        var scratch: std.heap.ArenaAllocator = .init(allocator);
        defer scratch.deinit();
        try std.testing.expect(
            std.meta.isError(
                parse_with(
                    TestDoc,
                    scratch.allocator(),
                    bytes[0..len],
                    NoRules{},
                ),
            ),
        );
    }

    // flips: either a clean error or a document; never a crash or a leak
    const copy = try allocator.dupe(u8, bytes);
    defer allocator.free(copy);
    for (0..copy.len)
        |index|
    {
        for ([_]u8{ 0x01, 0x80, 0xff })
            |mask|
        {
            copy[index] = bytes[index] ^ mask;
            var scratch: std.heap.ArenaAllocator = .init(allocator);
            defer scratch.deinit();
            _ = (
                parse_with(
                    TestDoc,
                    scratch.allocator(),
                    copy,
                    NoRules{},
                )
                catch {}
            );
        }
        copy[index] = bytes[index];
    }
}

test "tlb_reflect: hostile counts do not allocate"
{
    const allocator = std.testing.allocator;

    // `shapes` (index 8, length-delimited) claiming 2^32 items in a few bytes
    const hostile = [_]u8{
        // zig fmt: off
        9, // block length
        0,
        1, // version = 1
        8 << 2 | 2,
        5, // shapes: block of 5 bytes
        0x80,
        0x80,
        0x80,
        0x80,
        0x10, // count 2^32
    };
    // zig fmt: on
    // std.testing.allocator fails the test on any leak, and a hostile count
    // that was believed would fail the allocation
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    try std.testing.expectError(
        error.LengthExceedsData,
        parse_with(TestDoc, arena.allocator(), &hostile, NoRules{}),
    );
}

test "tlb_reflect: a hostile list count does not reserve memory up front"
{
    // `shapes` (index 8): a count of 100000 items, then bytes that are not
    // a valid item.  Allocating for the count first would need megabytes.
    var fixed: [64 * 1024]u8 = undefined;
    var fba: std.heap.FixedBufferAllocator = .init(&fixed);

    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    const root = try wire.begin_block(&out);
    try wire.write_varint(&out.writer, 0 << 2 | 0);
    try wire.write_varint(&out.writer, 1);
    try wire.write_varint(&out.writer, 8 << 2 | 2);
    const list = try wire.begin_block(&out);
    try wire.write_varint(&out.writer, 100_000);
    try out.writer.splatByteAll(0x7f, 100_000);
    try wire.end_block(&out, list);
    try wire.end_block(&out, root);

    try std.testing.expectError(
        error.InvalidTag,
        parse_with(TestDoc, fba.allocator(), out.written(), NoRules{}),
    );
}

test "tlb_reflect: nesting deeper than the limit is an error"
{
    const allocator = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();

    // metadata: arrays inside arrays, MAX_DEPTH + 10 deep, as the value of
    // a `?std.json.ObjectMap`-free document: a root list of values
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    for (0..wire.MAX_DEPTH + 10)
        |_|
    {
        try wire.write_varint(&out.writer, @intFromEnum(JsonTag.array));
        try wire.write_varint(&out.writer, 1);
    }
    try wire.write_varint(&out.writer, @intFromEnum(JsonTag.null_value));

    try std.testing.expectError(
        error.NestingTooDeep,
        parse_with(
            std.json.Value,
            arena.allocator(),
            out.written(),
            NoRules{},
        ),
    );
    try std.testing.expectError(
        error.NestingTooDeep,
        parse_with(
            SkippedValue,
            arena.allocator(),
            out.written(),
            NoRules{},
        ),
    );
}

/// Rules whose metadata is owned by `metadata_allocator` (see
/// `json_allocator`).
const OwningRules = struct {
    metadata_allocator: std.mem.Allocator,

    /// Return the allocator that owns decoded JSON beyond the reader's
    /// lifetime.
    pub fn json_allocator(
        self: OwningRules,
    ) std.mem.Allocator
    {
        return self.metadata_allocator;
    }

    pub const field_name = NoRules.field_name;
    pub const omit_defaults = false;
    pub const File = NoRules.File;
};

test "tlb_reflect: owned metadata survives the arena and leaks nothing"
{
    const allocator = std.testing.allocator;
    var source_arena: std.heap.ArenaAllocator = .init(allocator);
    defer source_arena.deinit();
    const doc = try sample_doc(source_arena.allocator());
    const bytes = try encode(allocator, doc, NoRules{});
    defer allocator.free(bytes);

    const rules: OwningRules = .{ .metadata_allocator = allocator };

    // success: the metadata outlives the arena, strings copied
    var meta: std.json.ObjectMap = undefined;
    {
        var arena: std.heap.ArenaAllocator = .init(allocator);
        defer arena.deinit();
        const parsed = try parse_with(
            TestDoc,
            arena.allocator(),
            bytes,
            rules,
        );
        meta = parsed.maybe_meta.?;
    }
    try std.testing.expectEqualStrings("alpha", meta.get("name").?.string);
    reflect.free_json(std.json.ObjectMap, allocator, meta);

    // failure at every truncation: whatever metadata was built is freed
    for (0..bytes.len)
        |len|
    {
        var arena: std.heap.ArenaAllocator = .init(allocator);
        defer arena.deinit();
        _ = (
            parse_with(
                TestDoc,
                arena.allocator(),
                bytes[0..len],
                rules,
            )
            catch continue
        );
        return error.TruncatedDocumentParsed;
    }
}

test "tlb_reflect: layout lists every reachable type with field indices"
{
    const text = comptime layout(TestDoc, NoRules);
    try std.testing.expect(
        std.mem.indexOf(u8, text, "  0 version varint") != null,
    );
    try std.testing.expectEqualStrings(
        "a__struct_b__union_",
        comptime stable_name("a__struct_123b__union_9"),
    );
    try std.testing.expect(
        std.mem.indexOf(u8, text, "  1 name bytes") != null,
    );
    try std.testing.expect(
        std.mem.indexOf(u8, text, "  4 ratio fixed64") != null,
    );
    try std.testing.expect(
        std.mem.indexOf(u8, text, "  13 maybe_meta bytes") != null,
    );
    // reachable types are described once
    try std.testing.expect(std.mem.indexOf(u8, text, "TestShape") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "  2 named") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "  1 green") != null);
    try std.testing.expectEqual(
        std.mem.indexOf(u8, text, "struct tlb_reflect.TestInner"),
        std.mem.lastIndexOf(u8, text, "struct tlb_reflect.TestInner"),
    );
}
