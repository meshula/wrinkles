//! TLB wire primitives: the byte-level encoding shared by every TLB value.
//!
//! - unsigned integers: LEB128 varints (at most 10 bytes)
//! - signed integers: zigzag, then varint
//! - `f64`: 8 bytes, little-endian IEEE 754 (NaN and infinities included)
//! - strings and byte blocks: varint length, then the bytes
//!
//! The `Reader` treats its input as hostile: every length is checked against
//! the bytes that remain before anything is allocated or sliced, varints are
//! bounded, and nesting depth is limited (`MAX_DEPTH`).  Reads never
//! allocate; strings and blocks are slices of the input.

const std = @import("std");

/// The deepest nesting a `Reader` accepts.  Every struct block, every
/// wrapped (length-delimited) field and every list or metadata container
/// counts one level, so a composition nested in a composition costs about
/// three (the struct, its `children` list and the child's struct): this
/// allows roughly 80 levels of nested compositions.
pub const MAX_DEPTH: u16 = 256;

/// The longest varint: ceil(64 / 7) bytes.
pub const MAX_VARINT_BYTES: usize = 10;

pub const ReadError = error{
    /// The input ended in the middle of a value.
    UnexpectedEndOfData,
    /// A varint is longer than 10 bytes or does not fit in 64 bits.
    InvalidVarint,
    /// A length or count is larger than the data that remains.
    LengthExceedsData,
    /// Values nest deeper than `MAX_DEPTH`.
    NestingTooDeep,
    /// A block was not consumed completely.
    TrailingData,
};

// ----------------------------------------------------------------------------
// Writing
// ----------------------------------------------------------------------------

/// Number of bytes `write_varint` writes for `value`.
pub fn varint_len(
    value: u64,
) usize
{
    var result: usize = 1;
    var rest = value >> 7;
    while (rest != 0)
    {
        result += 1;
        rest >>= 7;
    }
    return result;
}

/// Write an unsigned integer in seven-bit groups, least significant group
/// first.
pub fn write_varint(
    writer: *std.Io.Writer,
    value: u64,
) std.Io.Writer.Error!void
{
    var rest = value;
    while (rest >= 0x80)
    {
        try writer.writeByte(@as(u8, @truncate(rest)) | 0x80);
        rest >>= 7;
    }
    try writer.writeByte(@truncate(rest));
}

/// Maps signed values to unsigned ones so small magnitudes stay short:
/// 0, -1, 1, -2, ... -> 0, 1, 2, 3, ...
pub fn zigzag_encode(
    value: i64,
) u64
{
    return @bitCast((value << 1) ^ (value >> 63));
}

/// Recover a signed integer from its unsigned ZigZag representation.
pub fn zigzag_decode(
    value: u64,
) i64
{
    const half: i64 = @bitCast(value >> 1);
    const sign: i64 = -@as(i64, @bitCast(value & 1));
    return half ^ sign;
}

/// ZigZag-encode a signed integer and write it as a varint.
pub fn write_zigzag(
    writer: *std.Io.Writer,
    value: i64,
) std.Io.Writer.Error!void
{
    try write_varint(writer, zigzag_encode(value));
}

/// Write the eight bytes of the floating-point bit pattern in little-endian
/// order.
pub fn write_f64(
    writer: *std.Io.Writer,
    value: f64,
) std.Io.Writer.Error!void
{
    var bytes: [8]u8 = undefined;
    std.mem.writeInt(u64, &bytes, @bitCast(value), .little);
    try writer.writeAll(&bytes);
}

/// A varint length followed by `bytes`.
pub fn write_bytes(
    writer: *std.Io.Writer,
    bytes: []const u8,
) std.Io.Writer.Error!void
{
    try write_varint(writer, bytes.len);
    try writer.writeAll(bytes);
}

/// Start a length-prefixed block whose size is not known yet: reserves one
/// byte for its length and returns the block's start (pass it to
/// `end_block`).  Writing into a growing buffer and patching the length
/// afterwards avoids sizing every nested value in a first pass.
pub fn begin_block(
    out: *std.Io.Writer.Allocating,
) std.Io.Writer.Error!usize
{
    const start = out.written().len;
    try out.writer.writeByte(0);
    return start;
}

/// Finish the block started at `start`: writes its length before its body
/// (shifting the body by the extra length bytes, only needed for blocks of
/// 128 bytes or more).
pub fn end_block(
    out: *std.Io.Writer.Allocating,
    start: usize,
) std.Io.Writer.Error!void
{
    const body_len = out.written().len - start - 1;
    const prefix_len = varint_len(body_len);
    if (prefix_len > 1)
    {
        const extra = prefix_len - 1;
        try out.writer.splatByteAll(0, extra);
        const buf = out.written();
        std.mem.copyBackwards(
            u8,
            buf[start + prefix_len..][0..body_len],
            buf[start + 1..][0..body_len],
        );
    }
    var prefix: std.Io.Writer = .fixed(
        out.written()[start..][0..prefix_len],
    );
    try write_varint(&prefix, body_len);
}

// ----------------------------------------------------------------------------
// Reading
// ----------------------------------------------------------------------------

/// A bounds-checked cursor over `data`.
pub const Reader = struct {
    data: []const u8,
    pos: usize = 0,
    depth: u16 = 0,

    /// Start reading at the beginning of a borrowed byte slice.
    pub fn init(
        data: []const u8,
    ) Reader
    {
        return .{ .data = data };
    }

    /// Count the unread bytes in the current slice.
    pub fn remaining(
        self: Reader,
    ) usize
    {
        return self.data.len - self.pos;
    }

    /// Report whether the reader has consumed the entire slice.
    pub fn at_end(
        self: Reader,
    ) bool
    {
        return self.pos == self.data.len;
    }

    /// Fail unless every byte was consumed.
    pub fn expect_end(
        self: Reader,
    ) ReadError!void
    {
        if (!self.at_end())
        {
            return error.TrailingData;
        }
    }

    /// Consume one byte or fail if the input is exhausted.
    pub fn read_byte(
        self: *Reader,
    ) ReadError!u8
    {
        if (self.pos >= self.data.len)
        {
            return error.UnexpectedEndOfData;
        }
        const result = self.data[self.pos];
        self.pos += 1;
        return result;
    }

    /// Decode an unsigned varint, rejecting overflow and unterminated
    /// encodings.
    pub fn read_varint(
        self: *Reader,
    ) ReadError!u64
    {
        var result: u64 = 0;
        var shift: u7 = 0;
        for (0..MAX_VARINT_BYTES)
            |_|
        {
            const byte = try self.read_byte();
            const payload: u64 = byte & 0x7f;
            // the 10th byte holds only the top bit of a 64 bit value
            if (
                shift == 63
                and payload > 1
            )
            {
                return error.InvalidVarint;
            }
            result |= payload << @as(u6, @intCast(shift));
            if (byte & 0x80 == 0)
            {
                return result;
            }
            shift += 7;
        }
        return error.InvalidVarint;
    }

    /// Read a varint and reverse its ZigZag encoding to recover a signed
    /// integer.
    pub fn read_zigzag(
        self: *Reader,
    ) ReadError!i64
    {
        return zigzag_decode(try self.read_varint());
    }

    /// Read eight little-endian bytes as a floating-point bit pattern.
    pub fn read_f64(
        self: *Reader,
    ) ReadError!f64
    {
        const bytes = try self.take(8);
        return @bitCast(std.mem.readInt(u64, bytes[0..8], .little));
    }

    /// The next `len` bytes, as a slice of the input.
    pub fn take(
        self: *Reader,
        len: u64,
    ) ReadError![]const u8
    {
        if (len > self.remaining())
        {
            return error.LengthExceedsData;
        }
        const n: usize = @intCast(len);
        const result = self.data[self.pos..][0..n];
        self.pos += n;
        return result;
    }

    /// A varint length followed by that many bytes (see `write_bytes`).
    pub fn read_bytes(
        self: *Reader,
    ) ReadError![]const u8
    {
        return try self.take(try self.read_varint());
    }

    /// An element count for a list whose elements are each at least
    /// `min_item_bytes` long (at least 1): rejects counts the remaining data
    /// cannot hold, so a hostile count cannot drive a huge allocation.
    pub fn read_count(
        self: *Reader,
        min_item_bytes: usize,
    ) ReadError!usize
    {
        const count = try self.read_varint();
        const per_item: u64 = @max(min_item_bytes, 1);
        if (count > self.remaining() / per_item)
        {
            return error.LengthExceedsData;
        }
        return @intCast(count);
    }

    /// A length-prefixed block as its own reader (nested values read inside
    /// it cannot run past it).  This reader moves past the block.  Depth
    /// carries over, plus one.
    pub fn read_block(
        self: *Reader,
    ) ReadError!Reader
    {
        const bytes = try self.read_bytes();
        if (self.depth >= MAX_DEPTH)
        {
            return error.NestingTooDeep;
        }
        return .{ .data = bytes, .depth = self.depth + 1 };
    }

    /// Enter a nested value that is not a block (a list or metadata value).
    pub fn enter(
        self: *Reader,
    ) ReadError!void
    {
        if (self.depth >= MAX_DEPTH)
        {
            return error.NestingTooDeep;
        }
        self.depth += 1;
    }

    /// Balance a successful enter call by decrementing the nesting depth.
    pub fn leave(
        self: *Reader,
    ) void
    {
        std.debug.assert(self.depth > 0);
        self.depth -= 1;
    }
};

// ----------------------------------------------------------------------------
// Tests
// ----------------------------------------------------------------------------

fn encode_with(
    allocator: std.mem.Allocator,
    comptime func: anytype,
    value: anytype,
) ![]u8
{
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    try func(&out.writer, value);
    return try out.toOwnedSlice();
}

test "tlb_wire: varint round trips at every length boundary"
{
    const allocator = std.testing.allocator;
    // zig fmt: off
    const values = [_]u64{
        0, 1, 127, 128, 16383, 16384, (1 << 21) - 1, 1 << 21,
        (1 << 32) - 1, 1 << 32, (1 << 63) - 1, 1 << 63,
        std.math.maxInt(u64),
    };
    // zig fmt: on

    for (values)
        |value|
    {
        const bytes = try encode_with(allocator, write_varint, value);
        defer allocator.free(bytes);
        try std.testing.expectEqual(varint_len(value), bytes.len);

        var reader: Reader = .init(bytes);
        try std.testing.expectEqual(value, try reader.read_varint());
        try reader.expect_end();
    }
}

test "tlb_wire: varint known encodings"
{
    const allocator = std.testing.allocator;
    const bytes = try encode_with(allocator, write_varint, @as(u64, 300));
    defer allocator.free(bytes);
    try std.testing.expectEqualSlices(u8, &.{ 0xac, 0x02 }, bytes);
}

test "tlb_wire: zigzag round trips and keeps small values short"
{
    const allocator = std.testing.allocator;
    try std.testing.expectEqual(@as(u64, 0), zigzag_encode(0));
    try std.testing.expectEqual(@as(u64, 1), zigzag_encode(-1));
    try std.testing.expectEqual(@as(u64, 2), zigzag_encode(1));
    try std.testing.expectEqual(@as(u64, 3), zigzag_encode(-2));

    const values = [_]i64{
        0,
        1,
        -1,
        63,
        -64,
        64,
        -65,
        1001,
        std.math.maxInt(i64),
        std.math.minInt(i64),
    };
    for (values)
        |value|
    {
        try std.testing.expectEqual(
            value,
            zigzag_decode(zigzag_encode(value)),
        );

        const bytes = try encode_with(allocator, write_zigzag, value);
        defer allocator.free(bytes);
        var reader: Reader = .init(bytes);
        try std.testing.expectEqual(value, try reader.read_zigzag());
        try reader.expect_end();
    }
}

test "tlb_wire: f64 round trips bit for bit (NaN, infinities, -0)"
{
    const allocator = std.testing.allocator;
    const values = [_]f64{
        0,
        -0.0,
        1.0,
        -1.5,
        1.0 / 3.0,
        1e300,
        5e-324,
        std.math.inf(f64),
        -std.math.inf(f64),
        std.math.nan(f64),
    };
    for (values)
        |value|
    {
        const bytes = try encode_with(allocator, write_f64, value);
        defer allocator.free(bytes);
        try std.testing.expectEqual(@as(usize, 8), bytes.len);

        var reader: Reader = .init(bytes);
        const result = try reader.read_f64();
        try std.testing.expectEqual(
            @as(u64, @bitCast(value)),
            @as(u64, @bitCast(result)),
        );
    }
}

test "tlb_wire: bytes and strings borrow from the input"
{
    const allocator = std.testing.allocator;
    const bytes = try encode_with(allocator, write_bytes, "hello \xff world");
    defer allocator.free(bytes);

    var reader: Reader = .init(bytes);
    const result = try reader.read_bytes();
    try std.testing.expectEqualStrings("hello \xff world", result);
    try std.testing.expect(
        (
            @intFromPtr(result.ptr) >= @intFromPtr(bytes.ptr)
            and (@intFromPtr(result.ptr) < @intFromPtr(bytes.ptr) + bytes.len)
        ),
    );
    try reader.expect_end();

    const empty = try encode_with(allocator, write_bytes, "");
    defer allocator.free(empty);
    var empty_reader: Reader = .init(empty);
    try std.testing.expectEqual(
        @as(usize, 0),
        (try empty_reader.read_bytes()).len,
    );
}

test "tlb_wire: truncated input is an error, never a crash"
{
    const allocator = std.testing.allocator;

    var empty: Reader = .init(&.{});
    try std.testing.expectError(error.UnexpectedEndOfData, empty.read_byte());
    try std.testing.expectError(
        error.UnexpectedEndOfData,
        empty.read_varint(),
    );

    // a varint with its continuation bit set, and nothing after it
    var cut: Reader = .init(&.{0x80});
    try std.testing.expectError(error.UnexpectedEndOfData, cut.read_varint());

    // every prefix of an f64 and of a string is rejected
    const f = try encode_with(allocator, write_f64, @as(f64, 1.25));
    defer allocator.free(f);
    for (0..f.len)
        |len|
    {
        var reader: Reader = .init(f[0..len]);
        try std.testing.expectError(
            error.LengthExceedsData,
            reader.read_f64(),
        );
    }
    const s = try encode_with(allocator, write_bytes, "abcdef");
    defer allocator.free(s);
    for (0..s.len)
        |len|
    {
        var reader: Reader = .init(s[0..len]);
        try std.testing.expect(std.meta.isError(reader.read_bytes()));
    }
}

test "tlb_wire: hostile lengths and counts are rejected before use"
{
    // a string claiming 2^64 - 1 bytes
    // zig fmt: off
    var huge: Reader = .init(&.{
        0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01, 'x',
    });
    // zig fmt: on

    try std.testing.expectError(error.LengthExceedsData, huge.read_bytes());

    // a list claiming a billion 8-byte items in a 4 byte buffer
    var count: Reader = .init(&.{ 0x80, 0x94, 0xeb, 0xdc, 0x03, 1, 2, 3, 4 });
    try std.testing.expectError(error.LengthExceedsData, count.read_count(8));

    // a count that fits is accepted, with min_item_bytes of 0 treated as 1
    var ok: Reader = .init(&.{ 3, 1, 2, 3 });
    try std.testing.expectEqual(@as(usize, 3), try ok.read_count(0));
}

test "tlb_wire: overlong and overflowing varints are rejected"
{
    // 11 continuation bytes
    // zig fmt: off
    var long: Reader = .init(&.{
        0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x00,
    });
    try std.testing.expectError(error.InvalidVarint, long.read_varint());

    // 10th byte carries more than the top bit of a u64
    var overflow: Reader = .init(&.{
        0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x02,
    });
    try std.testing.expectError(error.InvalidVarint, overflow.read_varint());

    // the largest valid value is accepted
    var max: Reader = .init(&.{
        0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01,
    });
    // zig fmt: on

    try std.testing.expectEqual(
        std.math.maxInt(u64),
        try max.read_varint(),
    );
}

test "tlb_wire: blocks are bounded and nesting depth is limited"
{
    const allocator = std.testing.allocator;

    // block [len=2][7, 9] followed by one more byte
    var reader: Reader = .init(&.{ 2, 7, 9, 42 });
    var block = try reader.read_block();
    try std.testing.expectEqual(@as(u8, 7), try block.read_byte());
    try std.testing.expectEqual(@as(u8, 9), try block.read_byte());
    try block.expect_end();
    // a block cannot read past its own end
    try std.testing.expectError(error.UnexpectedEndOfData, block.read_byte());
    // the outer reader moved past the whole block
    try std.testing.expectEqual(@as(u8, 42), try reader.read_byte());

    // a block that is not consumed completely is reported
    var partial: Reader = .init(&.{ 2, 7, 9 });
    var partial_block = try partial.read_block();
    _ = try partial_block.read_byte();
    try std.testing.expectError(
        error.TrailingData,
        partial_block.expect_end(),
    );

    // MAX_DEPTH + 1 nested blocks, each holding the next (an empty block
    // innermost); built from the inside out
    var data: std.ArrayList(u8) = .empty;
    defer data.deinit(allocator);
    try data.append(allocator, 0);
    for (0..MAX_DEPTH)
        |_|
    {
        var prefix_buf: [MAX_VARINT_BYTES]u8 = undefined;
        var prefix: std.Io.Writer = .fixed(&prefix_buf);
        try write_varint(&prefix, data.items.len);
        try data.insertSlice(allocator, 0, prefix.buffered());
    }
    var deep: Reader = .init(data.items);
    var failed = false;
    while (true)
    {
        const inner = (
            deep.read_block()
            catch |err| {
                try std.testing.expectEqual(error.NestingTooDeep, err);
                failed = true;
                break;
            }
        );
        if (inner.data.len == 0)
        {
            break;
        }
        deep = inner;
    }
    try std.testing.expect(failed);

    // enter / leave follow the same limit
    var counter: Reader = .init(&.{});
    for (0..MAX_DEPTH)
        |_|
    {
        try counter.enter();
    }
    try std.testing.expectError(error.NestingTooDeep, counter.enter());
    counter.leave();
    try counter.enter();
}

test "tlb_wire: begin_block / end_block patch lengths of every size"
{
    const allocator = std.testing.allocator;
    // 127 is the longest body with a one byte length, 128 needs two bytes,
    // 16384 needs three
    const sizes = [_]usize{ 0, 1, 127, 128, 300, 16383, 16384, 70000 };
    for (sizes)
        |size|
    {
        var out: std.Io.Writer.Allocating = .init(allocator);
        defer out.deinit();

        try write_varint(&out.writer, 7);
        const start = try begin_block(&out);
        for (0..size)
            |index|
        {
            try out.writer.writeByte(@truncate(index));
        }
        try end_block(&out, start);
        try write_varint(&out.writer, 9);

        var reader: Reader = .init(out.written());
        try std.testing.expectEqual(@as(u64, 7), try reader.read_varint());
        const block = try reader.read_block();
        try std.testing.expectEqual(size, block.data.len);
        for (0..size)
            |index|
        {
            try std.testing.expectEqual(
                @as(u8, @truncate(index)),
                block.data[index],
            );
        }
        try std.testing.expectEqual(@as(u64, 9), try reader.read_varint());
        try reader.expect_end();
    }
}

test "tlb_wire: nested blocks patch independently"
{
    const allocator = std.testing.allocator;
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();

    const outer = try begin_block(&out);
    const inner = try begin_block(&out);
    try out.writer.splatByteAll(0xab, 200);
    try end_block(&out, inner);
    try out.writer.writeByte(0xcd);
    try end_block(&out, outer);

    var reader: Reader = .init(out.written());
    var outer_block = try reader.read_block();
    const inner_block = try outer_block.read_block();
    try std.testing.expectEqual(@as(usize, 200), inner_block.data.len);
    try std.testing.expectEqual(@as(u8, 0xcd), try outer_block.read_byte());
    try outer_block.expect_end();
    try reader.expect_end();
}
