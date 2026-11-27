//! TLA text: a small reflection-based reader/writer for the TLA syntax.
//!
//! The syntax is a subset of Zig literals:
//!
//! - structs:   `.{ .field = value, }` (the document root omits the braces)
//! - unions:    `.tag(value)`, or `.tag` for a void payload
//! - enums:     `.name`
//! - lists:     `[ value, ]`
//! - strings:   `"escaped"` or consecutive `\\multiline` lines
//! - numbers, `true`, `false`, `null`, `inf`, `nan`
//! - metadata (`std.json.Value`): `{ "key": value, }`, `[ ... ]`, strings,
//!   numbers, bools and null
//! - `// comments` anywhere whitespace is allowed
//!
//! Values are (de)serialized by comptime dispatch on their type.  Structs
//! map fields by name (missing fields take their defaults, unknown fields
//! are an error), null optional fields are omitted when writing, and
//! `SkippedValue` consumes any value while parsing without building it.

const std = @import("std");

/// Parses any value and discards it, without allocating.
pub const SkippedValue = struct {};

pub const WriteError = std.Io.Writer.Error || error{InvalidMetadataValue};

pub const ParseError = error{
    OutOfMemory,
    UnexpectedCharacter,
    UnknownField,
    DuplicateField,
    MissingField,
    InvalidNumber,
    InvalidString,
    InvalidTag,
    WrongArrayLength,
    InvalidMetadataValue,
};

/// Where parsing failed (1-based).
pub const Diagnostics = struct {
    line: usize = 0,
    column: usize = 0,
};

const INDENT = "    ";

// ----------------------------------------------------------------------------
// Writer
// ----------------------------------------------------------------------------

/// Write `value` as a TLA document.  A struct root is written without its
/// enclosing braces.
pub fn write(
    writer: *std.Io.Writer,
    value: anytype,
) WriteError!void
{
    const T = @TypeOf(value);
    if (@typeInfo(T) == .@"struct" and T != std.json.ObjectMap)
    {
        try write_fields(writer, value, 0);
    }
    else
    {
        try write_value(writer, value, 0);
        try writer.writeAll("\n");
    }
}

fn write_indent(
    writer: *std.Io.Writer,
    level: usize,
) WriteError!void
{
    for (0..level)
        |_|
    {
        try writer.writeAll(INDENT);
    }
}

/// Write each non-null field of `value` as `.name = value,` on its own line.
fn write_fields(
    writer: *std.Io.Writer,
    value: anytype,
    level: usize,
) WriteError!void
{
    const info = @typeInfo(@TypeOf(value)).@"struct";
    inline for (info.field_names, info.field_types)
        |name, FieldType|
    {
        const field_value = @field(value, name);
        const is_null = switch (@typeInfo(FieldType)) {
            .optional => field_value == null,
            else => false,
        };
        if (!is_null)
        {
            try write_indent(writer, level);
            try write_tag(writer, name);
            try writer.writeAll(" = ");
            try write_value(writer, field_value, level);
            try writer.writeAll(",\n");
        }
    }
}

fn write_value(
    writer: *std.Io.Writer,
    value: anytype,
    level: usize,
) WriteError!void
{
    const T = @TypeOf(value);
    if (T == std.json.Value)
    {
        return write_json(writer, value, level);
    }
    if (T == std.json.ObjectMap)
    {
        return write_object(writer, value, level);
    }

    switch (@typeInfo(T)) {
        .bool, .int, .float, .comptime_int, .comptime_float => {
            try writer.print("{}", .{ value });
        },
        .@"enum" => {
            try write_tag(writer, @tagName(value));
        },
        .optional => {
            if (value)
                |inner|
            {
                try write_value(writer, inner, level);
            }
            else
            {
                try writer.writeAll("null");
            }
        },
        .pointer => |ptr| switch (ptr.size) {
            .slice => {
                if (ptr.child == u8)
                {
                    try write_string(writer, value);
                }
                else
                {
                    try write_list(writer, value, level);
                }
            },
            .one => try write_value(writer, value.*, level),
            else => @compileError("unsupported pointer: " ++ @typeName(T)),
        },
        .array => try write_list(writer, &value, level),
        .@"struct" => {
            if (@typeInfo(T).@"struct".field_names.len == 0)
            {
                return writer.writeAll(".{}");
            }
            try writer.writeAll(".{\n");
            try write_fields(writer, value, level + 1);
            try write_indent(writer, level);
            try writer.writeAll("}");
        },
        .@"union" => |info| {
            if (info.tag_type == null)
            {
                @compileError("untagged union: " ++ @typeName(T));
            }
            switch (value) {
                inline else => |payload, tag| {
                    try write_tag(writer, @tagName(tag));
                    if (@TypeOf(payload) != void)
                    {
                        try writer.writeAll("(");
                        try write_value(writer, payload, level);
                        try writer.writeAll(")");
                    }
                },
            }
        },
        else => @compileError("unsupported type: " ++ @typeName(T)),
    }
}

/// `.name`, or `.@"name"` if `name` is not made of identifier characters.
/// (After a `.` there are no reserved words: `.null` and `.error` are
/// plain tags.)
fn write_tag(
    writer: *std.Io.Writer,
    name: []const u8,
) WriteError!void
{
    try writer.writeAll(".");
    const plain = name.len > 0 and for (name)
        |char|
    {
        if (!is_ident_char(char))
        {
            break false;
        }
    }
    else true;
    if (plain)
    {
        try writer.writeAll(name);
    }
    else
    {
        try writer.writeAll("@");
        try write_string(writer, name);
    }
}

fn is_ident_char(
    char: u8,
) bool
{
    return std.ascii.isAlphanumeric(char) or char == '_';
}

fn write_string(
    writer: *std.Io.Writer,
    str: []const u8,
) WriteError!void
{
    try writer.print("\"{f}\"", .{ std.zig.fmtString(str) });
}

/// Lists of scalars are written on one line, other lists one item per line.
fn write_list(
    writer: *std.Io.Writer,
    items: anytype,
    level: usize,
) WriteError!void
{
    const Item = @TypeOf(items[0]);
    const inline_items = switch (@typeInfo(Item)) {
        .bool, .int, .float => true,
        else => false,
    };
    try write_items(writer, items, level, inline_items);
}

fn write_items(
    writer: *std.Io.Writer,
    items: anytype,
    level: usize,
    inline_items: bool,
) WriteError!void
{
    if (items.len == 0)
    {
        return writer.writeAll("[]");
    }
    try writer.writeAll(if (inline_items) "[" else "[\n");
    for (items, 0..)
        |item, index|
    {
        if (inline_items)
        {
            if (index > 0)
            {
                try writer.writeAll(", ");
            }
            try write_value(writer, item, level);
        }
        else
        {
            try write_indent(writer, level + 1);
            try write_value(writer, item, level + 1);
            try writer.writeAll(",\n");
        }
    }
    if (!inline_items)
    {
        try write_indent(writer, level);
    }
    try writer.writeAll("]");
}

fn write_json(
    writer: *std.Io.Writer,
    value: std.json.Value,
    level: usize,
) WriteError!void
{
    switch (value) {
        .null => try writer.writeAll("null"),
        .bool => |b| try writer.print("{}", .{ b }),
        .integer => |i| try writer.print("{}", .{ i }),
        .float => |f| {
            // keep a float a float when read back
            var buf: [64]u8 = undefined;
            const text = std.fmt.bufPrint(&buf, "{}", .{ f }) catch unreachable;
            try writer.writeAll(text);
            if (std.mem.indexOfAny(u8, text, ".eEn") == null)
            {
                try writer.writeAll(".0");
            }
        },
        .number_string => return error.InvalidMetadataValue,
        .string => |s| try write_string(writer, s),
        .array => |arr| {
            var all_scalars = true;
            for (arr.items)
                |item|
            {
                switch (item) {
                    .array, .object => all_scalars = false,
                    else => {},
                }
            }
            try write_items(writer, arr.items, level, all_scalars);
        },
        .object => |obj| try write_object(writer, obj, level),
    }
}

fn write_object(
    writer: *std.Io.Writer,
    obj: std.json.ObjectMap,
    level: usize,
) WriteError!void
{
    if (obj.count() == 0)
    {
        return writer.writeAll("{}");
    }
    try writer.writeAll("{\n");
    var iter = obj.iterator();
    while (iter.next())
        |entry|
    {
        try write_indent(writer, level + 1);
        try write_string(writer, entry.key_ptr.*);
        try writer.writeAll(": ");
        try write_json(writer, entry.value_ptr.*, level + 1);
        try writer.writeAll(",\n");
    }
    try write_indent(writer, level);
    try writer.writeAll("}");
}

// ----------------------------------------------------------------------------
// Parser
// ----------------------------------------------------------------------------

/// Parse a TLA document `source` as a `T`.
///
/// The result may borrow from `source` and is allocated with `allocator`
/// without being freed piecewise: use an arena.  On failure, the position
/// of the error is stored in `maybe_diagnostics`.
pub fn parse(
    comptime T: type,
    allocator: std.mem.Allocator,
    source: [:0]const u8,
    maybe_diagnostics: ?*Diagnostics,
) ParseError!T
{
    var parser: Parser = .{ .allocator = allocator, .source = source };
    return parser.parse_document(T) catch
        |err|
    {
        if (maybe_diagnostics)
            |diagnostics|
        {
            diagnostics.* = parser.position();
        }
        return err;
    };
}

const Parser = struct {
    allocator: std.mem.Allocator,
    source: [:0]const u8,
    index: usize = 0,

    fn position(
        self: *const Parser,
    ) Diagnostics
    {
        const end = @min(self.index, self.source.len);
        const consumed = self.source[0..end];
        const line_start = (
            if (std.mem.lastIndexOfScalar(u8, consumed, '\n'))
                |nl|
                nl + 1
            else
                0
        );
        return .{
            .line = std.mem.count(u8, consumed, "\n") + 1,
            .column = end - line_start + 1,
        };
    }

    fn parse_document(
        self: *Parser,
        comptime T: type,
    ) ParseError!T
    {
        self.skip_whitespace();
        const braced = std.mem.startsWith(u8, self.rest(), ".{");
        const result = (
            if (@typeInfo(T) == .@"struct" and !braced)
                try self.parse_fields(T, 0)
            else
                try self.parse_value(T)
        );
        self.skip_whitespace();
        if (self.peek() != 0)
        {
            return error.UnexpectedCharacter;
        }
        return result;
    }

    // --- lexing helpers -----------------------------------------------------

    fn rest(
        self: *const Parser,
    ) []const u8
    {
        return self.source[self.index..];
    }

    fn peek(
        self: *const Parser,
    ) u8
    {
        return self.source[self.index];
    }

    /// Skip spaces, newlines and `//` comments.
    fn skip_whitespace(
        self: *Parser,
    ) void
    {
        while (true)
        {
            switch (self.peek()) {
                ' ', '\t', '\r', '\n' => self.index += 1,
                '/' => {
                    if (self.source[self.index + 1] != '/')
                    {
                        return;
                    }
                    while (self.peek() != '\n' and self.peek() != 0)
                    {
                        self.index += 1;
                    }
                },
                else => return,
            }
        }
    }

    fn expect(
        self: *Parser,
        char: u8,
    ) ParseError!void
    {
        self.skip_whitespace();
        if (self.peek() != char or char == 0)
        {
            return error.UnexpectedCharacter;
        }
        self.index += 1;
    }

    /// Start of a list item: false (and consume `close`) if the list ends.
    /// `close` 0 is the end of the document.
    fn item_follows(
        self: *Parser,
        close: u8,
    ) bool
    {
        self.skip_whitespace();
        if (self.peek() == close)
        {
            if (close != 0)
            {
                self.index += 1;
            }
            return false;
        }
        return true;
    }

    /// End of a list item: true if another may follow, false (and consume
    /// `close`) if the list ends.
    fn item_separator(
        self: *Parser,
        close: u8,
    ) ParseError!bool
    {
        self.skip_whitespace();
        if (self.peek() == ',')
        {
            self.index += 1;
            return true;
        }
        if (self.item_follows(close))
        {
            return error.UnexpectedCharacter;
        }
        return false;
    }

    /// A bare word: number, `true`, `false`, `null`, `inf`, `nan`.
    fn word(
        self: *Parser,
    ) []const u8
    {
        self.skip_whitespace();
        const start = self.index;
        while (true)
        {
            switch (self.peek()) {
                'a'...'z', 'A'...'Z', '0'...'9', '_', '.', '+', '-' => {
                    self.index += 1;
                },
                else => break,
            }
        }
        return self.source[start..self.index];
    }

    /// `.name` or `.@"name"`: the name.
    fn tag(
        self: *Parser,
    ) ParseError![]const u8
    {
        try self.expect('.');
        if (self.peek() == '@')
        {
            self.index += 1;
            return try self.parse_string();
        }
        const start = self.index;
        while (is_ident_char(self.peek()))
        {
            self.index += 1;
        }
        if (start == self.index)
        {
            return error.UnexpectedCharacter;
        }
        return self.source[start..self.index];
    }

    fn parse_string(
        self: *Parser,
    ) ParseError![]const u8
    {
        self.skip_whitespace();
        if (self.peek() == '"')
        {
            const literal = try self.scan_quoted();
            if (std.mem.indexOfScalar(u8, literal, '\\') == null)
            {
                return literal[1 .. literal.len - 1];
            }
            return std.zig.string_literal.parseAlloc(
                self.allocator,
                literal,
            )
            catch |err| switch (err) {
                error.OutOfMemory => error.OutOfMemory,
                else => error.InvalidString,
            };
        }

        var result: std.ArrayList(u8) = .empty;
        var first = true;
        while (try self.next_multiline())
            |line|
        {
            if (!first)
            {
                try result.append(self.allocator, '\n');
            }
            try result.appendSlice(self.allocator, line);
            first = false;
        }
        if (first)
        {
            return error.UnexpectedCharacter;
        }
        return result.items;
    }

    /// A `"..."` literal including its quotes.
    fn scan_quoted(
        self: *Parser,
    ) ParseError![]const u8
    {
        const start = self.index;
        self.index += 1;
        while (true)
        {
            switch (self.peek()) {
                '"' => break,
                '\\' => {
                    if (self.source[self.index + 1] == 0)
                    {
                        return error.InvalidString;
                    }
                    self.index += 2;
                },
                0, '\n' => return error.InvalidString,
                else => self.index += 1,
            }
        }
        self.index += 1;
        return self.source[start..self.index];
    }

    /// The content of the next `\\` line, or null if there is none.
    fn next_multiline(
        self: *Parser,
    ) ParseError!?[]const u8
    {
        self.skip_whitespace();
        if (!std.mem.startsWith(u8, self.rest(), "\\\\"))
        {
            return null;
        }
        self.index += 2;
        const start = self.index;
        while (self.peek() != '\n' and self.peek() != 0)
        {
            self.index += 1;
        }
        return std.mem.trimEnd(u8, self.source[start..self.index], "\r");
    }

    // --- typed values -------------------------------------------------------

    fn parse_value(
        self: *Parser,
        comptime T: type,
    ) ParseError!T
    {
        if (T == SkippedValue)
        {
            try self.skip_value();
            return .{};
        }
        if (T == std.json.Value)
        {
            return try self.parse_json();
        }
        if (T == std.json.ObjectMap)
        {
            self.skip_whitespace();
            if (self.peek() != '{')
            {
                return error.UnexpectedCharacter;
            }
            return (try self.parse_json()).object;
        }

        switch (@typeInfo(T)) {
            .bool => {
                const text = self.word();
                if (std.mem.eql(u8, text, "true"))
                {
                    return true;
                }
                if (std.mem.eql(u8, text, "false"))
                {
                    return false;
                }
                return error.UnexpectedCharacter;
            },
            .int => return std.fmt.parseInt(T, self.word(), 0) catch {
                return error.InvalidNumber;
            },
            .float => return std.fmt.parseFloat(T, self.word()) catch {
                return error.InvalidNumber;
            },
            .optional => |opt| {
                self.skip_whitespace();
                if (std.mem.startsWith(u8, self.rest(), "null"))
                {
                    const saved = self.index;
                    if (std.mem.eql(u8, self.word(), "null"))
                    {
                        return null;
                    }
                    self.index = saved;
                }
                return try self.parse_value(opt.child);
            },
            .@"enum" => {
                return std.meta.stringToEnum(T, try self.tag()) orelse {
                    return error.InvalidTag;
                };
            },
            .@"union" => return try self.parse_union(T),
            .@"struct" => {
                try self.expect('.');
                try self.expect('{');
                return try self.parse_fields(T, '}');
            },
            .pointer => |ptr| switch (ptr.size) {
                .slice => {
                    if (ptr.child == u8)
                    {
                        return try self.parse_string();
                    }
                    return try self.parse_slice(ptr.child);
                },
                .one => {
                    const result = try self.allocator.create(ptr.child);
                    result.* = try self.parse_value(ptr.child);
                    return result;
                },
                else => @compileError("unsupported pointer: " ++ @typeName(T)),
            },
            .array => |arr| {
                const items = try self.parse_slice(arr.child);
                if (items.len != arr.len)
                {
                    return error.WrongArrayLength;
                }
                return items[0..arr.len].*;
            },
            else => @compileError("unsupported type: " ++ @typeName(T)),
        }
    }

    fn parse_union(
        self: *Parser,
        comptime T: type,
    ) ParseError!T
    {
        const name = try self.tag();
        const info = @typeInfo(T).@"union";
        inline for (info.field_names, info.field_types)
            |field_name, FieldType|
        {
            if (std.mem.eql(u8, name, field_name))
            {
                if (FieldType == void)
                {
                    return @unionInit(T, field_name, {});
                }
                try self.expect('(');
                const payload = try self.parse_value(FieldType);
                try self.expect(')');
                return @unionInit(T, field_name, payload);
            }
        }
        return error.InvalidTag;
    }

    /// Fields of a struct up to `close` (the opening brace is consumed).
    fn parse_fields(
        self: *Parser,
        comptime T: type,
        close: u8,
    ) ParseError!T
    {
        const info = @typeInfo(T).@"struct";
        var result: T = undefined;
        var seen: std.StaticBitSet(info.field_names.len) = .empty;

        while (self.item_follows(close))
        {
            const name = try self.tag();
            try self.expect('=');
            var found = false;
            inline for (info.field_names, info.field_types, 0..)
                |field_name, FieldType, index|
            {
                if (!found and std.mem.eql(u8, name, field_name))
                {
                    if (seen.isSet(index))
                    {
                        return error.DuplicateField;
                    }
                    seen.set(index);
                    @field(result, field_name) = (
                        try self.parse_value(FieldType)
                    );
                    found = true;
                }
            }
            if (!found)
            {
                return error.UnknownField;
            }
            if (!try self.item_separator(close))
            {
                break;
            }
        }

        inline for (
            info.field_names,
            info.field_types,
            info.field_attrs,
            0..,
        ) |field_name, FieldType, attrs, index|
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

    fn parse_slice(
        self: *Parser,
        comptime Item: type,
    ) ParseError![]Item
    {
        try self.expect('[');
        var items: std.ArrayList(Item) = .empty;
        while (self.item_follows(']'))
        {
            try items.append(self.allocator, try self.parse_value(Item));
            if (!try self.item_separator(']'))
            {
                break;
            }
        }
        return try items.toOwnedSlice(self.allocator);
    }

    // --- metadata (std.json.Value) ------------------------------------------

    fn parse_json(
        self: *Parser,
    ) ParseError!std.json.Value
    {
        self.skip_whitespace();
        switch (self.peek()) {
            '{' => {
                self.index += 1;
                var obj: std.json.ObjectMap = .empty;
                while (self.item_follows('}'))
                {
                    const key = try self.parse_string();
                    try self.expect(':');
                    const entry = try obj.getOrPut(self.allocator, key);
                    if (entry.found_existing)
                    {
                        return error.DuplicateField;
                    }
                    entry.value_ptr.* = try self.parse_json();
                    if (!try self.item_separator('}'))
                    {
                        break;
                    }
                }
                return .{ .object = obj };
            },
            '[' => {
                self.index += 1;
                var arr: std.json.Array = .init(self.allocator);
                while (self.item_follows(']'))
                {
                    try arr.append(try self.parse_json());
                    if (!try self.item_separator(']'))
                    {
                        break;
                    }
                }
                return .{ .array = arr };
            },
            '"', '\\' => return .{ .string = try self.parse_string() },
            else => {},
        }

        const text = self.word();
        if (text.len == 0)
        {
            return error.InvalidMetadataValue;
        }
        const keywords = [_]struct { []const u8, std.json.Value }{
            .{ "null", .null },
            .{ "true", .{ .bool = true } },
            .{ "false", .{ .bool = false } },
        };
        for (keywords)
            |keyword|
        {
            if (std.mem.eql(u8, text, keyword[0]))
            {
                return keyword[1];
            }
        }

        const digits = std.mem.trimStart(u8, text, "+-");
        const is_hex = std.mem.startsWith(u8, digits, "0x");
        const is_float = (
            std.mem.indexOfScalar(u8, digits, '.') != null
            or (!is_hex and std.mem.indexOfAny(u8, digits, "eE") != null)
            or std.ascii.startsWithIgnoreCase(digits, "inf")
            or std.ascii.startsWithIgnoreCase(digits, "nan")
        );
        if (!is_float)
        {
            if (std.fmt.parseInt(i64, text, 0))
                |integer|
            {
                return .{ .integer = integer };
            }
            else |_| {}
        }
        const float = std.fmt.parseFloat(f64, text) catch {
            return error.InvalidMetadataValue;
        };
        return .{ .float = float };
    }

    // --- skipping -----------------------------------------------------------

    /// Consume any one value without building it.
    fn skip_value(
        self: *Parser,
    ) ParseError!void
    {
        self.skip_whitespace();
        switch (self.peek()) {
            '.' => {
                if (self.source[self.index + 1] == '{')
                {
                    self.index += 2;
                    while (self.item_follows('}'))
                    {
                        _ = try self.tag();
                        try self.expect('=');
                        try self.skip_value();
                        if (!try self.item_separator('}'))
                        {
                            break;
                        }
                    }
                    return;
                }
                _ = try self.tag();
                self.skip_whitespace();
                if (self.peek() == '(')
                {
                    self.index += 1;
                    try self.skip_value();
                    try self.expect(')');
                }
            },
            '{' => {
                self.index += 1;
                while (self.item_follows('}'))
                {
                    try self.skip_string();
                    try self.expect(':');
                    try self.skip_value();
                    if (!try self.item_separator('}'))
                    {
                        break;
                    }
                }
            },
            '[' => {
                self.index += 1;
                while (self.item_follows(']'))
                {
                    try self.skip_value();
                    if (!try self.item_separator(']'))
                    {
                        break;
                    }
                }
            },
            '"', '\\' => try self.skip_string(),
            else => {
                if (self.word().len == 0)
                {
                    return error.UnexpectedCharacter;
                }
            },
        }
    }

    fn skip_string(
        self: *Parser,
    ) ParseError!void
    {
        self.skip_whitespace();
        if (self.peek() == '"')
        {
            _ = try self.scan_quoted();
            return;
        }
        var any = false;
        while (try self.next_multiline())
            |_|
        {
            any = true;
        }
        if (!any)
        {
            return error.UnexpectedCharacter;
        }
    }
};

// ----------------------------------------------------------------------------
// Tests
// ----------------------------------------------------------------------------

const TestEnum = enum { picture, audio, @"error" };

const TestUnion = union(enum) {
    time,
    rate: u32,
    nested: struct { values: [2]f64 },
};

const TestNode = struct {
    name: []const u8 = "",
    maybe_child: ?*TestNode = null,
};

const TestDoc = struct {
    name: []const u8,
    count: i64 = 7,
    ratio: f64,
    flag: bool,
    kind: TestEnum,
    choices: []TestUnion,
    point: [2]f64,
    maybe_missing: ?u8 = null,
    node: TestNode,
    meta: ?std.json.ObjectMap = null,
    skipped: SkippedValue = .{},
};

fn expect_round_trip(
    allocator: std.mem.Allocator,
    source: [:0]const u8,
) !TestDoc
{
    const doc = try parse(TestDoc, allocator, source, null);

    var out: std.Io.Writer.Allocating = .init(allocator);
    try write(&out.writer, doc);
    const text = try allocator.dupeSentinel(u8, out.written(), 0);
    const again = try parse(TestDoc, allocator, text, null);

    var out2: std.Io.Writer.Allocating = .init(allocator);
    try write(&out2.writer, again);
    try std.testing.expectEqualStrings(text, out2.written());
    return again;
}

test "tla_text: round trip of every construct"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const doc = try expect_round_trip(
        allocator,
        \\// a comment
        \\.name = "a \"quoted\"\nname",
        \\.ratio = 1.25,
        \\.flag = true,
        \\.kind = .@"error",
        \\.choices = [
        \\    .time,
        \\    .rate(24), // trailing comment
        \\    .nested(.{ .values = [inf, -0.5] }),
        \\],
        \\.point = [0, 1e3],
        \\.node = .{ .name = "root", .maybe_child = .{ .name = "leaf" } },
        \\.meta = {
        \\    "s": "x",
        \\    "i": -3,
        \\    "f": 2.0,
        \\    "b": false,
        \\    "n": null,
        \\    "list": [1, "two", [3]],
        \\    "obj": {},
        \\},
        \\.skipped = .anything(.{ .x = [1, { "k": .q }] }),
        ,
    );

    try std.testing.expectEqualStrings("a \"quoted\"\nname", doc.name);
    try std.testing.expectEqual(@as(i64, 7), doc.count);
    try std.testing.expectEqual(TestEnum.@"error", doc.kind);
    try std.testing.expectEqual(@as(usize, 3), doc.choices.len);
    try std.testing.expectEqual(@as(u32, 24), doc.choices[1].rate);
    try std.testing.expect(std.math.isInf(doc.choices[2].nested.values[0]));
    try std.testing.expectEqual(@as(f64, 1000), doc.point[1]);
    try std.testing.expectEqual(@as(?u8, null), doc.maybe_missing);
    try std.testing.expectEqualStrings(
        "leaf",
        doc.node.maybe_child.?.name,
    );

    const meta = doc.meta.?;
    try std.testing.expectEqual(@as(i64, -3), meta.get("i").?.integer);
    try std.testing.expectEqual(@as(f64, 2.0), meta.get("f").?.float);
    try std.testing.expect(meta.get("n").? == .null);
    try std.testing.expectEqualStrings(
        "two",
        meta.get("list").?.array.items[1].string,
    );
}

test "tla_text: braced root and multiline strings"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    const doc = try parse(
        TestDoc,
        arena.allocator(),
        \\.{
        \\    .name =
        \\        \\line one
        \\        \\line two
        \\    ,
        \\    .ratio = 1, .flag = false, .kind = .audio,
        \\    .choices = [], .point = [1, 2], .node = .{},
        \\    .meta = { "m":
        \\        \\multi
        \\    },
        \\}
        ,
        null,
    );
    try std.testing.expectEqualStrings("line one\nline two", doc.name);
    try std.testing.expectEqualStrings(
        "multi",
        doc.meta.?.get("m").?.string,
    );
}

test "tla_text: errors"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const base =
        \\// errors are found before missing fields are checked
        \\.ratio = 1, .flag = true, .node = .{},
        \\
    ;
    const cases = [_]struct { err: ParseError, text: [:0]const u8 }{
        .{ .err = error.MissingField, .text = base },
        .{ .err = error.UnknownField, .text = base ++ ".name = \"\", .bogus = 1" },
        .{ .err = error.DuplicateField, .text = base ++ ".name = \"\", .flag = true" },
        .{ .err = error.InvalidTag, .text = base ++ ".name = \"\", .kind = .video" },
        .{ .err = error.InvalidTag, .text = base ++ ".name = \"\", .choices = [.minute]" },
        .{ .err = error.InvalidNumber, .text = base ++ ".name = \"\", .count = 1.5" },
        .{ .err = error.WrongArrayLength, .text = base ++ ".name = \"\", .point = [1]" },
        .{ .err = error.UnexpectedCharacter, .text = base ++ ".name = \"\" .count = 1" },
        .{ .err = error.InvalidMetadataValue, .text = base ++ ".name = \"\", .meta = { \"e\": .enum_value }" },
        .{ .err = error.DuplicateField, .text = base ++ ".name = \"\", .meta = { \"a\": 1, \"a\": 2 }" },
    };
    for (cases)
        |case|
    {
        try std.testing.expectError(
            case.err,
            parse(TestDoc, allocator, case.text, null),
        );
    }

    var diagnostics: Diagnostics = .{};
    _ = parse(
        TestDoc,
        allocator,
        base ++ ".name = \"\",\n  .bogus = 1",
        &diagnostics,
    ) catch {};
    try std.testing.expectEqual(@as(usize, 4), diagnostics.line);
}

test "tla_text: number_string metadata is rejected on write"
{
    var obj: std.json.ObjectMap = .empty;
    defer obj.deinit(std.testing.allocator);
    try obj.put(std.testing.allocator, "n", .{ .number_string = "1" });

    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try std.testing.expectError(
        error.InvalidMetadataValue,
        write(&out.writer, .{ .meta = obj }),
    );
}
