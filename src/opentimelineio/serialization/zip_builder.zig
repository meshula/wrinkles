//! Builds ZIP archives entry by entry with whatever header values a caller
//! needs, valid or not: for tests and for the TLZ conformance corpus (see
//! `bundle_lint.zig`), which need archives no real tool would write.
//!
//! Entries are stored (never compressed) unless `Entry.method` says
//! otherwise; the data is written as given either way.

const std = @import("std");

const zip = std.zip;

/// Build ZIP fixtures in memory with separate entry and central directory
/// buffers.
pub const ZipBuilder = struct {
    entries: std.Io.Writer.Allocating,
    central: std.Io.Writer.Allocating,
    count: u16 = 0,
    /// The archive's comment, written in the end record.
    archive_comment: []const u8 = "",

    /// Specify an archive member and optional header overrides for malformed
    /// fixtures.
    pub const Entry = struct {
        name: []const u8,
        /// The entry's data as stored.
        data: []const u8 = "",
        method: zip.CompressionMethod = .store,
        encrypted: bool = false,
        /// The declared uncompressed size (default: `data.len`).
        maybe_uncompressed_size: ?u32 = null,
        /// The CRC32 written in the headers (default: the data's).
        maybe_crc32: ?u32 = null,
        /// Written as the extra field of both headers.
        extra: []const u8 = "",
        /// The entry's comment (central directory only).
        comment: []const u8 = "",
        /// The local header's modification time, if it should differ from
        /// the central directory's (0).
        maybe_local_mod_time: ?u16 = null,
        /// Give the central directory header this local header offset in a
        /// ZIP64 extra field (the header's own field is set to 0xFFFFFFFF),
        /// instead of the entry's real one.
        maybe_zip64_local_offset: ?u64 = null,
        /// Only add a central directory header, pointing at the local
        /// header (and data) at this offset, written by an earlier entry
        /// with a name of the same length.
        maybe_shared_offset: ?u32 = null,
    };

    /// A builder that allocates with `allocator`.
    pub fn init(
        allocator: std.mem.Allocator,
    ) ZipBuilder
    {
        return .{
            .entries = .init(allocator),
            .central = .init(allocator),
        };
    }

    /// Free what the builder holds (not the bytes `finish` returned).
    pub fn deinit(
        self: *ZipBuilder,
    ) void
    {
        self.entries.deinit();
        self.central.deinit();
    }

    /// Add an entry; returns the offset of its local header.
    pub fn add(
        self: *ZipBuilder,
        entry: Entry,
    ) !u32
    {
        const uncompressed_size = (
            entry.maybe_uncompressed_size
            orelse @as(u32, @intCast(entry.data.len))
        );
        const crc32 = (
            entry.maybe_crc32
            orelse std.hash.Crc32.hash(entry.data)
        );
        const flags: u16 = if (entry.encrypted) 1 else 0;
        const local_mod_time = entry.maybe_local_mod_time orelse 0;
        const offset = (
            entry.maybe_shared_offset
            orelse offset_blk: {
                const offset: u32 = @intCast(self.entries.written().len);
                try self.entries.writer.writeStruct(
                    zip.LocalFileHeader{
                        .signature = zip.local_file_header_sig,
                        .version_needed_to_extract = 20,
                        .flags = @bitCast(flags),
                        .compression_method = entry.method,
                        .last_modification_time = local_mod_time,
                        .last_modification_date = 0,
                        .crc32 = crc32,
                        .compressed_size = @intCast(entry.data.len),
                        .uncompressed_size = uncompressed_size,
                        .filename_len = @intCast(entry.name.len),
                        .extra_len = @intCast(entry.extra.len),
                    },
                    .little,
                );
                try self.entries.writer.writeAll(entry.name);
                try self.entries.writer.writeAll(entry.extra);
                try self.entries.writer.writeAll(entry.data);
                break :offset_blk offset;
            }
        );
        // a ZIP64 field (id 1) holding the local header offset
        var zip64_extra: [12]u8 = undefined;
        const central_extra: []const u8 = blk: {
            const zip64_offset = (
                entry.maybe_zip64_local_offset
                orelse {
                    break :blk entry.extra;
                }
            );
            std.mem.writeInt(u16, zip64_extra[0..2], 1, .little);
            std.mem.writeInt(u16, zip64_extra[2..4], 8, .little);
            std.mem.writeInt(u64, zip64_extra[4..12], zip64_offset, .little);
            break :blk &zip64_extra;
        };
        try self.central.writer.writeStruct(
            zip.CentralDirectoryFileHeader{
                .signature = zip.central_file_header_sig,
                .version_made_by = 20,
                .version_needed_to_extract = 20,
                .flags = @bitCast(flags),
                .compression_method = entry.method,
                .last_modification_time = 0,
                .last_modification_date = 0,
                .crc32 = crc32,
                .compressed_size = @intCast(entry.data.len),
                .uncompressed_size = uncompressed_size,
                .filename_len = @intCast(entry.name.len),
                .extra_len = @intCast(central_extra.len),
                .comment_len = @intCast(entry.comment.len),
                .disk_number = 0,
                .internal_file_attributes = 0,
                .external_file_attributes = 0,
                .local_file_header_offset = (
                    if (entry.maybe_zip64_local_offset != null) 0xFFFFFFFF
                    else offset
                ),
            },
            .little,
        );
        try self.central.writer.writeAll(entry.name);
        try self.central.writer.writeAll(central_extra);
        try self.central.writer.writeAll(entry.comment);
        self.count += 1;
        return offset;
    }

    /// The archive's bytes, owned by the caller.
    pub fn finish(
        self: *ZipBuilder,
        allocator: std.mem.Allocator,
    ) ![]u8
    {
        const cd_offset: u32 = @intCast(self.entries.written().len);
        const cd_size: u32 = @intCast(self.central.written().len);
        var out: std.Io.Writer.Allocating = .init(allocator);
        errdefer out.deinit();
        try out.writer.writeAll(self.entries.written());
        try out.writer.writeAll(self.central.written());
        try out.writer.writeStruct(
            zip.EndRecord{
                .signature = zip.end_record_sig,
                .disk_number = 0,
                .central_directory_disk_number = 0,
                .record_count_disk = self.count,
                .record_count_total = self.count,
                .central_directory_size = cd_size,
                .central_directory_offset = cd_offset,
                .comment_len = @intCast(self.archive_comment.len),
            },
            .little,
        );
        try out.writer.writeAll(self.archive_comment);
        return try out.toOwnedSlice();
    }
};

test "zip_builder: entries, comments and extra fields round trip"
{
    const allocator = std.testing.allocator;
    var builder: ZipBuilder = .init(allocator);
    defer builder.deinit();
    builder.archive_comment = "archive";
    _ = try builder.add(
        .{ .name = "a.txt", .data = "hello", .extra = "xy", .comment = "c" },
    );
    const bytes = try builder.finish(allocator);
    defer allocator.free(bytes);

    const end_record = std.mem.bytesAsValue(
        zip.EndRecord,
        (
            bytes[bytes.len - "archive".len - @sizeOf(zip.EndRecord)..][0..@sizeOf(
                zip.EndRecord,
            )]
        ),
    );
    try std.testing.expectEqual(1, end_record.record_count_total);
    try std.testing.expectEqual(7, end_record.comment_len);
    try std.testing.expectEqualStrings("archive", bytes[bytes.len - 7..]);
    // the local header carries the correct CRC of the data
    const local = std.mem.bytesAsValue(
        zip.LocalFileHeader,
        bytes[0..@sizeOf(zip.LocalFileHeader)],
    );
    try std.testing.expectEqual(std.hash.Crc32.hash("hello"), local.crc32);
    try std.testing.expectEqual(2, local.extra_len);
}
