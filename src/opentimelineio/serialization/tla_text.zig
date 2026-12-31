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
//!
//! `write_with` / `parse_with` take a `rules` value (see `NoRules`) that can
//! rename fields, omit fields at their default value, and swap a type for a
//! file-side view of it (`File(T)`, with `to_file` / `from_file`).
//!
//! A rules value may also declare `json_allocator()`: metadata is then
//! allocated with it (strings copied out of the source), so it can outlive
//! the parse allocator, and a failed parse frees the metadata it built.

const std = @import("std");

const reflect = @import("reflect.zig");

/// Parses any value and discards it, without allocating.
pub const SkippedValue = struct {};

/// Errors a `rules` conversion (`to_file` / `from_file`) may return.
pub const ConversionError = error{
    OutOfMemory,
    MissingDiscretePartition,
    DiscretePartitionRequired,
    UnknownMetadataHash,
    ConflictingClipMetadata,
};

pub const WriteError = (
    std.Io.Writer.Error
    || ConversionError
    || error{InvalidMetadataValue}
);

pub const ParseError = (
    ConversionError
    || error{
        UnexpectedCharacter,
        UnknownField,
        DuplicateField,
        MissingField,
        InvalidNumber,
        InvalidString,
        InvalidTag,
        WrongArrayLength,
        InvalidMetadataValue,
    }
);

/// Where parsing failed (1-based).
pub const Diagnostics = struct {
    line: usize = 0,
    column: usize = 0,
};

const INDENT = "    ";

const JSON_KEYWORDS: std.StaticStringMap(std.json.Value) = .initComptime(
    .{
        .{ "null", .null },
        .{ "true", std.json.Value{ .bool = true } },
        .{ "false", std.json.Value{ .bool = false } },
    },
);

// ----------------------------------------------------------------------------
// Rules
// ----------------------------------------------------------------------------

/// The identity rules: field names as declared, every non-null field
/// written, no file views.  A rules value provides the same declarations;
/// `to_file` / `from_file` are called with it (it may be a pointer to carry
/// state, such as an allocator or a metadata map).
pub const NoRules = struct {
    /// Name of field `name` in the file.
    pub fn field_name(
        comptime name: []const u8,
    ) []const u8
    {
        return name;
    }

    /// Omit fields whose value equals their declared default.
    pub const omit_defaults = false;

    /// The type `T` is written as (`T` itself: no view).
    pub fn File(
        comptime T: type,
    ) type
    {
        return T;
    }

    /// Pass a value through unchanged when writing without conversion rules.
    pub fn to_file(
        _: NoRules,
        comptime T: type,
        value: T,
    ) ConversionError!T
    {
        return value;
    }

    /// Return the parsed value unchanged when reading without conversion
    /// rules.
    pub fn from_file(
        _: NoRules,
        comptime T: type,
        file: T,
    ) ConversionError!T
    {
        return file;
    }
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
    try write_with(writer, value, NoRules{});
}

/// `write` with `rules` (see `NoRules`).
pub fn write_with(
    writer: *std.Io.Writer,
    value: anytype,
    rules: anytype,
) WriteError!void
{
    const T = @TypeOf(value);
    const Rules = RulesType(@TypeOf(rules));
    if (Rules.File(T) != T)
    {
        return write_with(writer, try rules.to_file(T, value), rules);
    }

    if (
        @typeInfo(T) == .@"struct"
        and T != std.json.ObjectMap
    )
    {
        try write_fields(writer, value, 0, rules);
    }
    else
    {
        try write_value(writer, value, 0, rules);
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

/// Write each non-null field of `value` as `.name = value,` on its own line
/// (skipping fields at their default if `rules` says so).
fn write_fields(
    writer: *std.Io.Writer,
    value: anytype,
    level: usize,
    rules: anytype,
) WriteError!void
{
    const Rules = RulesType(@TypeOf(rules));
    const info = @typeInfo(@TypeOf(value)).@"struct";
    inline for (info.field_names, info.field_types, info.field_attrs)
        |name, FieldType, attrs|
    {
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
                    is_default(field_value, default)
                else
                    false
            )
        );
        if (
            !is_null
            and !at_default
        )
        {
            try write_indent(writer, level);
            try write_tag(writer, comptime Rules.field_name(name));
            try writer.writeAll(" = ");
            try write_value(writer, field_value, level, rules);
            try writer.writeAll(",\n");
        }
    }
}

/// True if `value` equals `default` (for scalars, enums and slices; other
/// types are never considered at their default).
pub fn is_default(
    value: anytype,
    default: @TypeOf(value),
) bool
{
    return switch (@typeInfo(@TypeOf(value))) {
        .bool, .int, .float, .@"enum" => value == default,
        .pointer => |ptr| (
            ptr.size == .slice
            and (
                if (ptr.child == u8) std.mem.eql(u8, value, default)
                else (
                    value.len == 0
                    and default.len == 0
                )
            )
        ),
        else => false,
    };
}

fn write_value(
    writer: *std.Io.Writer,
    value: anytype,
    level: usize,
    rules: anytype,
) WriteError!void
{
    const T = @TypeOf(value);
    const Rules = RulesType(@TypeOf(rules));
    if (Rules.File(T) != T)
    {
        return write_value(writer, try rules.to_file(T, value), level, rules);
    }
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
            try writer.print("{}", .{value});
        },
        .@"enum" => {
            try write_tag(writer, @tagName(value));
        },
        .optional => {
            if (value)
                |inner|
            {
                try write_value(writer, inner, level, rules);
            }
            else
            {
                try writer.writeAll("null");
            }
        },
        .pointer => |ptr|
            switch (ptr.size) {
                .slice => {
                    if (ptr.child == u8)
                    {
                        try write_string(writer, value);
                    }
                    else
                    {
                        try write_items(
                            writer,
                            value,
                            level,
                            is_number(Rules.File(ptr.child)),
                            rules,
                        );
                    }
                },
                .one => try write_value(writer, value.*, level, rules),
                else =>
                    @compileError("unsupported pointer: " ++ @typeName(T)),
            },
        .array => |arr|
            try write_items(
                writer,
                &value,
                level,
                is_number(Rules.File(arr.child)),
                rules,
            ),
        .@"struct" => {
            if (@typeInfo(T).@"struct".field_names.len == 0)
            {
                return writer.writeAll(".{}");
            }
            try writer.writeAll(".{\n");
            try write_fields(writer, value, level + 1, rules);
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
                        try write_value(writer, payload, level, rules);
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
    if (
        name.len > 0
        and ident_len(name) == name.len
    )
    {
        try writer.writeAll(name);
    }
    else
    {
        try writer.writeAll("@");
        try write_string(writer, name);
    }
}

/// Length of the run of identifier characters at the start of `text`.
fn ident_len(
    text: []const u8,
) usize
{
    for (text, 0..)
        |char, index|
    {
        switch (char) {
            'a'...'z', 'A'...'Z', '0'...'9', '_' => {},
            else => return index,
        }
    }
    return text.len;
}

/// Write `str` quoted, escaped like `std.zig.fmtString`.
///
/// The fast path is an optimization only: the output is the same as
/// `fmtString`'s (see the test).  A string with nothing that could need
/// escaping, nearly all of them, is written as is, because metadata maps
/// hold millions of strings and formatting them one by one through
/// `fmtString` was the largest part of writing them.
fn write_string(
    writer: *std.Io.Writer,
    str: []const u8,
) WriteError!void
{
    // optimization: skip the escaper when there is nothing to escape
    if (might_need_escape(str))
    {
        try writer.print("\"{f}\"", .{std.zig.fmtString(str)});
        return;
    }
    try writer.writeByte('"');
    try writer.writeAll(str);
    try writer.writeByte('"');
}

/// Used by `write_string`'s fast path (an optimization; it must never
/// report false for a string `fmtString` would change).
///
/// True if `std.zig.fmtString` could write something other than `str`
/// itself: it passes printable ASCII through unchanged except `"` and `\`
/// (it escapes those, and control characters), and handles bytes from 0x7f
/// up (DEL, UTF-8) separately.  Conservative: any non-ASCII string is
/// reported, even valid UTF-8 that `fmtString` would pass through, so it
/// takes the slower path.
fn might_need_escape(
    str: []const u8,
) bool
{
    for (str)
        |byte|
    {
        if (
            byte < 0x20
            or byte == '"'
            or byte == '\\'
            or byte >= 0x7f
        )
        {
            return true;
        }
    }
    return false;
}

/// Lists of numbers and bools are written on one line.
fn is_number(
    comptime T: type,
) bool
{
    return switch (@typeInfo(T)) {
        .bool, .int, .float => true,
        else => false,
    };
}

/// `[a, b]` if `inline_items`, otherwise one item per line.
fn write_items(
    writer: *std.Io.Writer,
    items: anytype,
    level: usize,
    inline_items: bool,
    rules: anytype,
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
            try write_value(writer, item, level, rules);
        }
        else
        {
            try write_indent(writer, level + 1);
            try write_value(writer, item, level + 1, rules);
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
        .bool => |b| try writer.print("{}", .{b}),
        .integer => |i| try writer.print("{}", .{i}),
        .float => |f| {
            // keep a float a float when read back (the buffer holds the
            // longest decimal expansion of any f64: 1e308 has 309 digits)
            var buf: [std.fmt.float.bufferSize(.decimal, f64)]u8 = undefined;
            const text = std.fmt.bufPrint(&buf, "{}", .{f}) catch unreachable;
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
            try write_items(writer, arr.items, level, all_scalars, NoRules{});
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
    return try parse_with(T, allocator, source, maybe_diagnostics, NoRules{});
}

/// `parse` with `rules` (see `NoRules`).
pub fn parse_with(
    comptime T: type,
    allocator: std.mem.Allocator,
    source: [:0]const u8,
    maybe_diagnostics: ?*Diagnostics,
    rules: anytype,
) ParseError!T
{
    const Rules = RulesType(@TypeOf(rules));
    var parser: Parser = .{
        .allocator = allocator,
        .source = source,
        .maybe_json_allocator = (
            if (@hasDecl(Rules, "json_allocator")) rules.json_allocator()
            else null
        ),
    };
    return (
        parser.parse_document(T, rules)
        catch |err| {
            if (maybe_diagnostics)
                |diagnostics|
            {
                diagnostics.* = parser.position();
            }
            return err;
        }
    );
}

/// The source text of the value of the root field `name` (e.g.
/// `"schema_version"`), or null if the document has no such field.
///
/// Stops at the first match and builds nothing, so a field written first
/// costs one line of scanning.  `allocator` is only used to unescape
/// `.@"quoted"` field names; use an arena.  The position of a syntax error
/// is stored in `maybe_diagnostics`.
pub fn root_field_span(
    allocator: std.mem.Allocator,
    source: [:0]const u8,
    name: []const u8,
    maybe_diagnostics: ?*Diagnostics,
) ParseError!?[]const u8
{
    var parser: Parser = .{ .allocator = allocator, .source = source };
    return (
        parser.find_root_field(name)
        catch |err| {
            if (maybe_diagnostics)
                |diagnostics|
            {
                diagnostics.* = parser.position();
            }
            return err;
        }
    );
}

/// Parse the value at `span` (a slice of `source`, e.g. from
/// `root_field_span`) as a `T`.  Allocates like `parse`; metadata is
/// allocated with `maybe_json_allocator` if set (see `json_allocator`).
/// The position of a failure is stored in `maybe_diagnostics`.
pub fn parse_span(
    comptime T: type,
    allocator: std.mem.Allocator,
    source: [:0]const u8,
    span: []const u8,
    maybe_json_allocator: ?std.mem.Allocator,
    maybe_diagnostics: ?*Diagnostics,
) ParseError!T
{
    var parser: Parser = .{
        .allocator = allocator,
        .source = source,
        .index = @intFromPtr(span.ptr) - @intFromPtr(source.ptr),
        .maybe_json_allocator = maybe_json_allocator,
    };
    return (
        parser.parse_value(T, NoRules{})
        catch |err| {
            if (maybe_diagnostics)
                |diagnostics|
            {
                diagnostics.* = parser.position();
            }
            return err;
        }
    );
}

const Parser = struct {
    allocator: std.mem.Allocator,
    source: [:0]const u8,
    index: usize = 0,
    /// If set, metadata is allocated with it (strings copied) and freed by
    /// a failing parse.
    maybe_json_allocator: ?std.mem.Allocator = null,

    /// The source text of the value of the root field `name`, or null if
    /// there is none: scans the root's fields from the start, skipping each
    /// value without building it, and stops at the first match.  Leaves
    /// `self.index` where it stopped, so after a syntax error `position`
    /// is where the scan failed.  `root_field_span` wraps this to report
    /// that position.
    fn find_root_field(
        self: *Parser,
        name: []const u8,
    ) ParseError!?[]const u8
    {
        self.skip_whitespace();
        var close: u8 = 0;
        if (std.mem.startsWith(u8, self.rest(), ".{"))
        {
            self.index += 2;
            close = '}';
        }

        var first = true;
        while (try self.next_item(close, &first))
        {
            const field = try self.tag();
            try self.expect('=');
            self.skip_whitespace();
            const start = self.index;
            try self.skip_value();
            if (std.mem.eql(u8, field, name))
            {
                return self.source[start..self.index];
            }
        }
        return null;
    }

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
        rules: anytype,
    ) ParseError!T
    {
        const Rules = RulesType(@TypeOf(rules));
        if (Rules.File(T) != T)
        {
            return try rules.from_file(
                T,
                try self.parse_document(Rules.File(T), rules),
            );
        }

        self.skip_whitespace();
        const braced = std.mem.startsWith(u8, self.rest(), ".{");
        const result = (
            if (
                @typeInfo(T) == .@"struct"
                and !braced
            ) try self.parse_fields(T, 0, rules)
            else try self.parse_value(T, rules)
        );
        self.skip_whitespace();
        if (self.peek() != 0)
        {
            return error.UnexpectedCharacter;
        }
        return result;
    }

    // --- lexing helpers ----------------------------------------------------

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
                    while (
                        self.peek() != '\n'
                        and self.peek() != 0
                    )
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
        if (
            self.peek() != char
            or char == 0
        )
        {
            return error.UnexpectedCharacter;
        }
        self.index += 1;
    }

    /// Advance to the next item of a list ending in `close` (0: the end of
    /// the document).  Items are separated by commas, with an optional
    /// trailing comma.  Returns false (consuming `close`) at the end.
    fn next_item(
        self: *Parser,
        close: u8,
        first: *bool,
    ) ParseError!bool
    {
        self.skip_whitespace();
        if (
            !first.*
            and self.peek() != close
        )
        {
            try self.expect(',');
            self.skip_whitespace();
        }
        first.* = false;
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
        self.index += ident_len(self.rest());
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
        return try self.parse_string_with(self.allocator, false);
    }

    /// A string allocated with `allocator`; with `copy`, never borrowed
    /// from the source.
    fn parse_string_with(
        self: *Parser,
        allocator: std.mem.Allocator,
        copy: bool,
    ) ParseError![]const u8
    {
        self.skip_whitespace();
        if (self.peek() == '"')
        {
            const literal = try self.scan_quoted();
            if (std.mem.indexOfScalar(u8, literal, '\\') == null)
            {
                const content = literal[1..literal.len - 1];
                return (
                    if (copy) try allocator.dupe(u8, content)
                    else content
                );
            }
            return (
                std.zig.string_literal.parseAlloc(
                    allocator,
                    literal,
                )
                catch |err| switch (err) {
                    error.OutOfMemory => error.OutOfMemory,
                    else => error.InvalidString,
                }
            );
        }

        var result: std.ArrayList(u8) = .empty;
        errdefer result.deinit(allocator);
        var first = true;
        while (try self.next_multiline())
            |line|
        {
            if (!first)
            {
                try result.append(allocator, '\n');
            }
            try result.appendSlice(allocator, line);
            first = false;
        }
        if (first)
        {
            return error.UnexpectedCharacter;
        }
        return try result.toOwnedSlice(allocator);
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
        while (
            self.peek() != '\n'
            and self.peek() != 0
        )
        {
            self.index += 1;
        }
        return std.mem.trimEnd(u8, self.source[start..self.index], "\r");
    }

    // --- typed values ------------------------------------------------------

    fn parse_value(
        self: *Parser,
        comptime T: type,
        rules: anytype,
    ) ParseError!T
    {
        const Rules = RulesType(@TypeOf(rules));
        if (Rules.File(T) != T)
        {
            // a failing conversion leaves the view to be freed here
            const file = try self.parse_value(Rules.File(T), rules);
            errdefer self.free_json(Rules.File(T), file);
            return try rules.from_file(T, file);
        }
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
            const value = try self.parse_json();
            if (value != .object)
            {
                self.free_json(std.json.Value, value);
                return error.UnexpectedCharacter;
            }
            return value.object;
        }

        switch (@typeInfo(T)) {
            .bool => {
                const text = self.word();
                if (JSON_KEYWORDS.get(text))
                    |keyword|
                {
                    if (keyword == .bool)
                    {
                        return keyword.bool;
                    }
                }
                return error.UnexpectedCharacter;
            },
            .int =>
                return (
                    std.fmt.parseInt(T, self.word(), 0)
                    catch {
                        return error.InvalidNumber;
                    }
                ),
            .float =>
                return (
                    std.fmt.parseFloat(T, self.word())
                    catch {
                        return error.InvalidNumber;
                    }
                ),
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
                return try self.parse_value(opt.child, rules);
            },
            .@"enum" => {
                return (
                    std.meta.stringToEnum(T, try self.tag())
                    orelse {
                        return error.InvalidTag;
                    }
                );
            },
            .@"union" => return try self.parse_union(T, rules),
            .@"struct" => {
                try self.expect('.');
                try self.expect('{');
                return try self.parse_fields(T, '}', rules);
            },
            .pointer => |ptr|
                switch (ptr.size) {
                    .slice => {
                        if (ptr.child == u8)
                        {
                            return try self.parse_string();
                        }
                        return try self.parse_slice(ptr.child, rules);
                    },
                    .one => {
                        const result = try self.allocator.create(ptr.child);
                        result.* = try self.parse_value(ptr.child, rules);
                        return result;
                    },
                    else =>
                        @compileError("unsupported pointer: " ++ @typeName(T)),
                },
            .array => |arr| {
                const items = try self.parse_slice(arr.child, rules);
                errdefer self.free_json([]arr.child, items);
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
        rules: anytype,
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
                const payload = try self.parse_value(FieldType, rules);
                errdefer self.free_json(FieldType, payload);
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
        rules: anytype,
    ) ParseError!T
    {
        const Rules = RulesType(@TypeOf(rules));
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

        var first = true;
        while (try self.next_item(close, &first))
        {
            const name = try self.tag();
            try self.expect('=');
            var found = false;
            inline for (info.field_names, info.field_types, 0..)
                |field_name, FieldType, index|
            {
                const file_name = comptime Rules.field_name(field_name);
                if (
                    !found
                    and std.mem.eql(u8, name, file_name)
                )
                {
                    if (seen.isSet(index))
                    {
                        return error.DuplicateField;
                    }
                    @field(result, field_name) = (
                        try self.parse_value(FieldType, rules)
                    );
                    seen.set(index);
                    found = true;
                }
            }
            if (!found)
            {
                return error.UnknownField;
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

    fn parse_slice(
        self: *Parser,
        comptime Item: type,
        rules: anytype,
    ) ParseError![]Item
    {
        try self.expect('[');
        var items: std.ArrayList(Item) = .empty;
        errdefer self.free_json([]Item, items.items);
        var first = true;
        while (try self.next_item(']', &first))
        {
            const item = try self.parse_value(Item, rules);
            errdefer self.free_json(Item, item);
            try items.append(self.allocator, item);
        }
        return try items.toOwnedSlice(self.allocator);
    }

    // --- metadata (std.json.Value) -----------------------------------------

    fn parse_json(
        self: *Parser,
    ) ParseError!std.json.Value
    {
        const owned = self.maybe_json_allocator != null;
        const allocator = self.maybe_json_allocator orelse self.allocator;

        self.skip_whitespace();
        switch (self.peek()) {
            '{' => {
                self.index += 1;
                var result: std.json.Value = .{ .object = .empty };
                errdefer self.free_json(std.json.Value, result);
                var first = true;
                while (try self.next_item('}', &first))
                {
                    const key = try self.parse_string_with(allocator, owned);
                    errdefer if (owned)
                    {
                        allocator.free(key);
                    };
                    try self.expect(':');
                    if (result.object.contains(key))
                    {
                        return error.DuplicateField;
                    }
                    const value = try self.parse_json();
                    errdefer self.free_json(std.json.Value, value);
                    try result.object.put(allocator, key, value);
                }
                return result;
            },
            '[' => {
                self.index += 1;
                var result: std.json.Value = .{ .array = .init(allocator) };
                errdefer self.free_json(std.json.Value, result);
                var first = true;
                while (try self.next_item(']', &first))
                {
                    const value = try self.parse_json();
                    errdefer self.free_json(std.json.Value, value);
                    try result.array.append(value);
                }
                return result;
            },
            '"',
            '\\',
            =>
                return .{
                    .string = try self.parse_string_with(allocator, owned),
                },
            else => {},
        }

        const text = self.word();
        if (text.len == 0)
        {
            return error.InvalidMetadataValue;
        }
        if (JSON_KEYWORDS.get(text))
            |keyword|
        {
            return keyword;
        }

        const digits = std.mem.trimStart(u8, text, "+-");
        const is_hex = std.mem.startsWith(u8, digits, "0x");
        const is_float = (
            std.mem.indexOfScalar(u8, digits, '.') != null
            or (
                !is_hex
                and std.mem.indexOfAny(u8, digits, "eE") != null
            )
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
            else |_|
            {}
        }
        const float = (
            std.fmt.parseFloat(f64, text)
            catch {
                return error.InvalidMetadataValue;
            }
        );
        return .{ .float = float };
    }

    // --- skipping ----------------------------------------------------------

    /// Consume a string without unescaping or copying it.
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
        if (try self.next_multiline() == null)
        {
            return error.UnexpectedCharacter;
        }
        while (try self.next_multiline() != null)
        {}
    }

    /// Consume any one value without building it.
    fn skip_value(
        self: *Parser,
    ) ParseError!void
    {
        self.skip_whitespace();
        switch (self.peek()) {
            '.', '{' => {
                if (
                    self.peek() == '.'
                    and self.source[self.index + 1] != '{'
                )
                {
                    // `.tag` or `.tag(value)`
                    _ = try self.tag();
                    self.skip_whitespace();
                    if (self.peek() == '(')
                    {
                        self.index += 1;
                        try self.skip_value();
                        try self.expect(')');
                    }
                    return;
                }

                // `.{ .field = value }` or `{ "key": value }`
                const is_struct = self.peek() == '.';
                self.index += if (is_struct) 2 else 1;
                var first = true;
                while (try self.next_item('}', &first))
                {
                    if (is_struct)
                    {
                        _ = try self.tag();
                        try self.expect('=');
                    }
                    else
                    {
                        try self.skip_string();
                        try self.expect(':');
                    }
                    try self.skip_value();
                }
            },
            '[' => {
                self.index += 1;
                var first = true;
                while (try self.next_item(']', &first))
                {
                    try self.skip_value();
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
    maybe_meta: ?std.json.ObjectMap = null,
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
        \\.maybe_meta = {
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

    const meta = doc.maybe_meta.?;
    try std.testing.expectEqual(@as(i64, -3), meta.get("i").?.integer);
    try std.testing.expectEqual(@as(f64, 2.0), meta.get("f").?.float);
    try std.testing.expect(meta.get("n").? == .null);
    try std.testing.expectEqualStrings(
        "two",
        meta.get("list").?.array.items[1].string,
    );
}

test "tla_text: metadata floats of every magnitude round trip"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    // 2^255 and the extremes of f64: their decimal text is far longer than
    // a small buffer (this once truncated, or crashed in a debug build)
    for (
        [_]f64{
            5.789604461865809771178216e76,
            1.7976931348623157e308,
            -1.7976931348623157e308,
            5e-324,
            2.2250738585072014e-308,
            1e22,
            123456789012345680.0,
            -0.5,
        },
    ) |value|
    {
        var out: std.Io.Writer.Allocating = .init(allocator);
        try write_json(&out.writer, .{ .float = value }, 0);
        const source = try allocator.dupeSentinel(u8, out.written(), 0);
        const parsed = try parse_span(
            std.json.Value,
            allocator,
            source,
            source,
            null,
            null,
        );
        try std.testing.expectEqual(value, parsed.float);
    }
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
        \\    .maybe_meta = { "m":
        \\        \\multi
        \\    },
        \\}
        ,
        null,
    );
    try std.testing.expectEqualStrings("line one\nline two", doc.name);
    try std.testing.expectEqualStrings(
        "multi",
        doc.maybe_meta.?.get("m").?.string,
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
    // zig fmt: off
    const cases = [_]struct { err: ParseError, text: [:0]const u8 }{
        .{ .err = error.MissingField, .text = base },
        .{ .err = error.UnknownField, .text = base ++ ".name = \"\", .bogus = 1" },
        .{ .err = error.DuplicateField, .text = base ++ ".name = \"\", .flag = true" },
        .{ .err = error.InvalidTag, .text = base ++ ".name = \"\", .kind = .video" },
        .{ .err = error.InvalidTag, .text = base ++ ".name = \"\", .choices = [.minute]" },
        .{ .err = error.InvalidNumber, .text = base ++ ".name = \"\", .count = 1.5" },
        .{ .err = error.WrongArrayLength, .text = base ++ ".name = \"\", .point = [1]" },
        .{ .err = error.UnexpectedCharacter, .text = base ++ ".name = \"\" .count = 1" },
        .{ .err = error.InvalidMetadataValue, .text = base ++ ".name = \"\", .maybe_meta = { \"e\": .enum_value }" },
        .{ .err = error.DuplicateField, .text = base ++ ".name = \"\", .maybe_meta = { \"a\": 1, \"a\": 2 }" },
    };
    // zig fmt: on

    for (cases)
        |case|
    {
        try std.testing.expectError(
            case.err,
            parse(TestDoc, allocator, case.text, null),
        );
    }

    var diagnostics: Diagnostics = .{};
    _ = (
        parse(
            TestDoc,
            allocator,
            base ++ ".name = \"\",\n  .bogus = 1",
            &diagnostics,
        )
        catch {}
    );
    try std.testing.expectEqual(@as(usize, 4), diagnostics.line);
}

test "tla_text: root_field_span finds root fields only"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const source =
        \\.name = ".version = 9",
        \\.child = .{ .version = 8 },
        \\.meta = { "version": 7 },
        \\.version = 3,
        \\.after = 1,
    ;
    try std.testing.expectEqualStrings(
        "3",
        (try root_field_span(allocator, source, "version", null)).?,
    );
    try std.testing.expectEqualStrings(
        ".{ .version = 8 }",
        (try root_field_span(allocator, source, "child", null)).?,
    );
    try std.testing.expectEqual(
        null,
        try root_field_span(allocator, source, "missing", null),
    );
    try std.testing.expectEqualStrings(
        "2",
        (
            try root_field_span(
                allocator,
                ".{ .version = 2 }",
                "version",
                null,
            )
        ).?,
    );
    const child = (try root_field_span(allocator, source, "child", null)).?;
    const node = try parse_span(
        struct { version: u8 },
        allocator,
        source,
        child,
        null,
        null,
    );
    try std.testing.expectEqual(@as(u8, 8), node.version);
}

test "tla_text: write_string matches the standard escaper"
{
    const allocator = std.testing.allocator;

    const Check = struct {
        fn expect_same(
            str: []const u8,
        ) !void
        {
            var ours: std.Io.Writer.Allocating = .init(allocator);
            defer ours.deinit();
            try write_string(&ours.writer, str);

            var expected: std.Io.Writer.Allocating = .init(allocator);
            defer expected.deinit();
            try expected.writer.print("\"{f}\"", .{std.zig.fmtString(str)});

            try std.testing.expectEqualStrings(
                expected.written(),
                ours.written(),
            );
        }
    };

    // every byte alone, and between plain text
    for (0..256)
        |byte_value|
    {
        const byte: u8 = @intCast(byte_value);
        try Check.expect_same(&.{byte});
        try Check.expect_same(&.{ 'a', byte, 'b' });
        try Check.expect_same(&.{ byte, byte });
    }

    // plain text, empty strings, quotes, escapes, UTF-8 and invalid UTF-8
    for (
        [_][]const u8{
            "",
            "plain text 0123456789 ~!#$%&'()*+,-./:;<=>?@[]^_`{|}",
            "say \"hi\"",
            "back\\slash",
            "tab\there\nnew\r\n",
            "caf\xc3\xa9 \xe2\x80\xa8 \xef\xbb\xbf \xf0\x9f\x98\x80",
            "next line \xc2\x85 paragraph \xe2\x80\xa9 end",
            "bad \xff\xfe utf8 \xc3",
            "truncated \xe2\x80 in the middle of the text",
            "surrogate \xed\xa0\x80 and overlong \xc0\x80 sequences",
            "\x7f",
        },
    ) |str|
    {
        try Check.expect_same(str);
    }

    // a long plain string and the same with one byte to escape at the end
    var long: [4096]u8 = @splat('x');
    try Check.expect_same(&long);
    long[long.len - 1] = '"';
    try Check.expect_same(&long);

    // a long string of multibyte sequences
    const multibyte = "caf\xc3\xa9 \xe2\x80\xa8 \xf0\x9f\x98\x80 ";
    var long_utf8: [multibyte.len * 300]u8 = undefined;
    for (0..300)
        |i|
    {
        @memcpy(long_utf8[i * multibyte.len..][0..multibyte.len], multibyte);
    }
    try Check.expect_same(&long_utf8);
}

/// Test rules: drop a `maybe_` prefix, omit defaults, and write
/// `TestOrdinate` as a bare number.
const TestRules = struct {
    /// Strip the optional prefix for the field-name conversion test.
    pub fn field_name(
        comptime name: []const u8,
    ) []const u8
    {
        return (
            if (comptime std.mem.startsWith(u8, name, "maybe_")) name[6..]
            else name
        );
    }

    pub const omit_defaults = true;

    /// Represent test ordinates as f64 and leave other types unchanged.
    pub fn File(
        comptime T: type,
    ) type
    {
        return if (T == TestOrdinate) f64 else T;
    }

    /// Unwrap the test ordinate before writing its numeric value.
    pub fn to_file(
        _: TestRules,
        comptime T: type,
        value: T,
    ) ConversionError!File(T)
    {
        return (
            if (T == TestOrdinate) value.v
            else value
        );
    }

    /// Wrap a parsed number in the test ordinate type.
    pub fn from_file(
        _: TestRules,
        comptime T: type,
        file: File(T),
    ) ConversionError!T
    {
        return (
            if (T == TestOrdinate) .{ .v = file }
            else file
        );
    }
};

const TestOrdinate = struct { v: f64 };

const TestRulesDoc = struct {
    name: []const u8 = "",
    maybe_start: ?TestOrdinate = null,
    points: []const TestOrdinate = &.{},
    count: u8 = 0,
    kind: TestEnum = .picture,
};

test "tla_text: rules rename fields, omit defaults and map file views"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const doc: TestRulesDoc = .{
        .maybe_start = .{ .v = 1.5 },
        .points = &.{ .{ .v = 0 }, .{ .v = 2 } },
        .kind = .audio,
    };
    var out: std.Io.Writer.Allocating = .init(allocator);
    try write_with(&out.writer, doc, TestRules{});
    try std.testing.expectEqualStrings(
        \\.start = 1.5,
        \\.points = [0, 2],
        \\.kind = .audio,
        \\
        ,
        out.written(),
    );

    const text = try allocator.dupeSentinel(u8, out.written(), 0);
    const back = try parse_with(
        TestRulesDoc,
        allocator,
        text,
        null,
        TestRules{},
    );
    try std.testing.expectEqual(@as(f64, 1.5), back.maybe_start.?.v);
    try std.testing.expectEqual(@as(usize, 2), back.points.len);
    try std.testing.expectEqual(@as(f64, 2), back.points[1].v);
    try std.testing.expectEqual(@as(u8, 0), back.count);
    try std.testing.expectEqual(TestEnum.audio, back.kind);
}

/// Test rules that own metadata (see `json_allocator`).
const OwningRules = struct {
    metadata_allocator: std.mem.Allocator,

    /// Use separate storage for JSON values that must survive the parse.
    pub fn json_allocator(
        self: OwningRules,
    ) std.mem.Allocator
    {
        return self.metadata_allocator;
    }

    pub const field_name = NoRules.field_name;
    pub const omit_defaults = false;
    pub const File = NoRules.File;

    /// Keep the parsed value intact when testing metadata ownership.
    pub fn from_file(
        _: OwningRules,
        comptime T: type,
        file: T,
    ) ConversionError!T
    {
        return file;
    }
};

const OwningDoc = struct {
    meta: std.json.ObjectMap,
    items: []const struct {
        tag: []const u8,
        maybe_data: ?std.json.Value = null,
    },
    count: u8,
};

test "tla_text: owned metadata survives the parse and is freed on failure"
{
    const allocator = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const rules: OwningRules = .{ .metadata_allocator = allocator };

    // success: the metadata is allocated with `allocator`, strings copied
    const doc = try parse_with(
        OwningDoc,
        arena.allocator(),
        \\.meta = { "a": ["x", { "b": 1 }], "s": "text" },
        \\.items = [.{ .tag = "t", .maybe_data = { "k": "v" } }],
        \\.count = 1,
        ,
        null,
        rules,
    );
    try std.testing.expectEqualStrings("text", doc.meta.get("s").?.string);
    reflect.free_json(OwningDoc, allocator, doc);

    // failures after metadata was parsed leak nothing
    const failing = [_][:0]const u8{
        // in a later field
        \\.meta = { "a": [1, 2] }, .items = [], .count = 300,
        ,
        // inside a list, after an item with metadata
        \\.meta = { "a": 1 }, .items = [.{ .tag = "t", .maybe_data = [1] }, .{ .bad = 1 }], .count = 1,
        ,
        // inside the metadata itself
        \\.meta = { "a": { "b": [1, "two", .enum] } }, .items = [], .count = 1,
        ,
        // a duplicate key
        \\.meta = { "a": "x", "a": "y" }, .items = [], .count = 1,
        ,
        // a missing field, after everything else was parsed
        \\.meta = { "a": "x" }, .items = [.{ .tag = "t", .maybe_data = {} }],
        ,
    };
    for (failing)
        |source|
    {
        if (parse_with(OwningDoc, arena.allocator(), source, null, rules))
            |_|
        {
            return error.TestUnexpectedSuccess;
        }
        else |_|
        {}
    }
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
