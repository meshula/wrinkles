//! Conformance checks for TLZ/TLCZ bundles: the ground truth for what a
//! bundle is (used by `otio-lint-tlz`).
//!
//! A conforming bundle is exactly what `bundle.write_to_file` writes:
//! stored (uncompressed) entries, in the order `version.txt`, the content
//! entry, then `media/<name>` entries, with correct CRCs and no extra
//! fields or comments.  `lint_file` reports every violation it finds
//! (`Problem`), each with a stable `Code`, and also the verdict of the
//! library's reader (`bundle.read_from_file`), which is more lenient: a
//! conforming bundle passes both.
//!
//! The rules are written down in `docs/tlz_bundle_format.md`; every `Code`
//! is described there.  Codes are stable: add new ones, never reuse one.

const std = @import("std");

const zip = std.zip;

const adapter = @import("adapter.zig");
const bundle = @import("bundle.zig");
const bundle_utils = @import("bundle_utils.zig");
const format_m = @import("format.zig");

/// A rule a bundle can violate.  `@tagName` is the stable code.
pub const Code = enum {
    /// No readable ZIP structure: no end record, a central directory that
    /// is truncated, overlaps the end record or holds an unreadable entry.
    archive_unreadable,
    /// ZIP64 structures are used.
    zip64,
    /// The archive has a comment.
    archive_comment,
    /// An entry name is unsafe or unusable (absolute, backslash, NUL byte,
    /// an empty, `.` or `..` component, too long).
    bad_entry_name,
    /// An entry is a directory.
    directory_entry,
    /// An entry is neither `version.txt`, the content entry nor under
    /// `media/`.
    unexpected_entry,
    /// An entry is under a subdirectory of `media/`.
    media_subdirectory,
    /// Two media entries have the same name (ASCII case-insensitively).
    duplicate_media_name,
    /// `version.txt` appears more than once.
    duplicate_entry,
    /// There is no `version.txt`.
    missing_version_entry,
    /// There is no content entry.
    missing_content_entry,
    /// There is more than one content entry.
    multiple_content_entries,
    /// The content entry is of the other kind (a collection in a timeline
    /// bundle or the reverse).
    wrong_content_kind,
    /// The entries are not in the order `version.txt`, content, media.
    entry_order,
    /// An entry is compressed (only stored entries are allowed).
    compressed_entry,
    /// An entry is encrypted.
    encrypted_entry,
    /// An entry's compressed and uncompressed sizes differ.
    size_mismatch,
    /// An entry's data does not match its CRC32.
    crc_mismatch,
    /// An entry's data cannot be read: truncated, or its local header lies
    /// outside the file or disagrees with the central directory (they must
    /// agree on everything, timestamps included).
    entry_data_unreadable,
    /// Entries share data: their declared sizes add up to more than the
    /// file holds.
    overlapping_entries,
    /// An entry has an extra field.
    extra_field,
    /// An entry has a comment.
    entry_comment,

    /// The rule, as a sentence (the same text as in the spec).
    pub fn description(
        self: Code,
    ) []const u8
    {
        return switch (self) {
            .archive_unreadable => ("the file has no readable ZIP structure"),
            .zip64 => "ZIP64 structures are used",
            .archive_comment => "the archive has a comment",
            .bad_entry_name => (
                "an entry name is unsafe or unusable (absolute, backslash, "
                ++ "NUL byte, an empty, '.' or '..' component, too long)"
            ),
            .directory_entry => "an entry is a directory",
            .unexpected_entry => (
                "an entry is neither version.txt, the content entry nor "
                ++ "under media/"
            ),
            .media_subdirectory => (
                "a media entry is in a subdirectory of media/"
            ),
            .duplicate_media_name => (
                "two media entries have the same name (ASCII "
                ++ "case-insensitively)"
            ),
            .duplicate_entry => "version.txt appears more than once",
            .missing_version_entry => "there is no version.txt",
            .missing_content_entry => "there is no content entry",
            .multiple_content_entries => (
                "there is more than one content entry"
            ),
            .wrong_content_kind => (
                "the content entry is of the other kind (timeline vs. "
                ++ "collection)"
            ),
            .entry_order => (
                "the entries are not in the order version.txt, content, media"
            ),
            .compressed_entry => "an entry is compressed",
            .encrypted_entry => "an entry is encrypted",
            .size_mismatch => (
                "an entry's compressed and uncompressed sizes differ"
            ),
            .crc_mismatch => "an entry's data does not match its CRC32",
            .entry_data_unreadable => (
                "an entry's data cannot be read (truncated, or its local "
                ++ "header is outside the file or disagrees with the central "
                ++ "directory)"
            ),
            .overlapping_entries => (
                "entries share data (their declared sizes add up to more "
                ++ "than the file holds)"
            ),
            .extra_field => "an entry has an extra field",
            .entry_comment => "an entry has a comment",
        };
    }
};

/// One violation of a rule.
pub const Problem = struct {
    code: Code,
    /// The entry's name (`entry #N`, 1-based, if it has no usable name);
    /// empty for a problem of the archive as a whole.
    entry: []const u8,
    /// What exactly is wrong (may be empty).
    detail: []const u8,
};

/// The result of `lint_file`.
pub const Report = struct {
    /// Owns `problems` and the strings in `reader`.
    arena: std.heap.ArenaAllocator,
    /// Every violation found, in the order found.
    problems: []const Problem,
    /// What the library's reader (`bundle.read_from_file`) says.
    reader: ReaderVerdict,

    /// The library reader's verdict.
    pub const ReaderVerdict = struct {
        /// The error it failed with, or null if it read the bundle.
        maybe_error_name: ?[]const u8 = null,
        /// Where a text content failed to parse (1-based), if it did.
        line: usize = 0,
        column: usize = 0,
    };

    /// True if the bundle conforms and the reader accepts it.
    pub fn is_conforming(
        self: Report,
    ) bool
    {
        return (
            self.problems.len == 0
            and self.reader.maybe_error_name == null
        );
    }

    pub fn deinit(
        self: *Report,
    ) void
    {
        self.arena.deinit();
    }
};

/// Check the bundle at `filepath` (a `.tlz` if `bundle_format` is `.tlz`,
/// a `.tlcz` if `.tlcz`).  Problems with the bundle are in the result; an
/// error is returned only if the file cannot be opened or memory runs out.
pub fn lint_file(
    allocator: std.mem.Allocator,
    io: std.Io,
    filepath: []const u8,
    bundle_format: format_m.FileFormat,
) !Report
{
    std.debug.assert(adapter.descriptor(bundle_format).is_bundle);

    var arena: std.heap.ArenaAllocator = .init(allocator);
    errdefer arena.deinit();
    const scratch = arena.allocator();

    var problems: std.ArrayList(Problem) = .empty;
    try check_archive(scratch, io, filepath, bundle_format, &problems);

    // (before the arena is moved into the result: it allocates)
    const reader = try ask_reader(
        allocator,
        scratch,
        io,
        filepath,
        bundle_format,
    );
    return .{
        .arena = arena,
        .problems = problems.items,
        .reader = reader,
    };
}

/// What the library's reader says about the bundle.
fn ask_reader(
    allocator: std.mem.Allocator,
    scratch: std.mem.Allocator,
    io: std.Io,
    filepath: []const u8,
    bundle_format: format_m.FileFormat,
) !Report.ReaderVerdict
{
    var diagnostics: format_m.ParseDiagnostics = .{};
    var handle = (
        bundle.read_from_file(
            allocator,
            io,
            filepath,
            bundle_format,
            .{ .maybe_diagnostics = &diagnostics },
        )
        catch |err| {
            return .{
                .maybe_error_name = try scratch.dupe(u8, @errorName(err)),
                .line = diagnostics.line,
                .column = diagnostics.column,
            };
        }
    );
    handle.deinit(allocator);
    return .{};
}

/// The names the content entry may have in a bundle of `bundle_format`,
/// and in a bundle of the other kind.
fn content_names(
    bundle_format: format_m.FileFormat,
) struct { right: [2][]const u8, other: [2][]const u8 }
{
    const timeline = [2][]const u8{
        bundle_utils.BUNDLE_CONTENT_TLA,
        bundle_utils.BUNDLE_CONTENT_TLB,
    };
    const collection = [2][]const u8{
        bundle_utils.BUNDLE_CONTENT_TLCA,
        bundle_utils.BUNDLE_CONTENT_TLCB,
    };
    return (
        if (adapter.descriptor(bundle_format).is_collection) .{
            .right = collection,
            .other = timeline,
        }
        else .{ .right = timeline, .other = collection }
    );
}

const EntryKind = enum {
    version,
    content,
    wrong_content,
    media,
    other,
};

/// The archive's structure and entries (everything but the reader's
/// verdict).
fn check_archive(
    scratch: std.mem.Allocator,
    io: std.Io,
    filepath: []const u8,
    bundle_format: format_m.FileFormat,
    problems: *std.ArrayList(Problem),
) !void
{
    const file = try std.Io.Dir.cwd().openFile(io, filepath, .{});
    defer file.close(io);
    const stat = try file.stat(io);
    if (stat.kind == .directory)
    {
        return error.IsDir;
    }
    var reader_buf: [4096]u8 = undefined;
    var file_reader = file.reader(io, &reader_buf);

    var archive: Archive = .{
        .scratch = scratch,
        .problems = problems,
        .file_reader = &file_reader,
        .file_size = stat.size,
        .names = content_names(bundle_format),
    };

    // the end record: the archive's own properties, and the raw reason if
    // there is no readable structure
    bundle.check_zip64_locator(&file_reader, archive.file_size)
    catch {
        return archive.add(
            .archive_unreadable,
            "",
            "no end record, or a ZIP64 locator outside the file",
        );
    };
    _ = (
        zip.Iterator.init(&file_reader)
        catch |err| {
            return archive.add(.archive_unreadable, "", @errorName(err));
        }
    );
    const end_record = (
        zip.EndRecord.findFile(&file_reader)
        catch |err| {
            return archive.add(.archive_unreadable, "", @errorName(err));
        }
    );
    if (end_record.comment_len != 0)
    {
        try archive.add(.archive_comment, "", "");
    }
    if (end_record.need_zip64())
    {
        try archive.add(.zip64, "", "");
    }

    var checker = (
        bundle.EntryChecker.init(
            scratch,
            &file_reader,
            false,
        )
        catch {
            return archive.add(
                .archive_unreadable,
                "",
                (
                    "the central directory is truncated or overlaps the end "
                    ++ "record"
                ),
            );
        }
    );
    defer checker.deinit();

    while (true)
    {
        const index_before = checker.iter.cd_record_index;
        const maybe_entry = (
            checker.next()
            catch |err| {
                if (err != error.InvalidTlzArchive)
                {
                    return err;
                }
                const name = checker.last_error_name;
                // the entries are all read, but the central directory's size
                // is not what they take up
                if (
                    std.mem.eql(u8, name, "ZipCdOversized")
                    or std.mem.eql(u8, name, "ZipCdUndersized")
                )
                {
                    try archive.add(.archive_unreadable, "", name);
                    break;
                }
                const label = (
                    try archive.entry_label(archive.entry_count + 1)
                );
                if (std.mem.eql(u8, name, "ZipEncryptionUnsupported"))
                {
                    try archive.add(.encrypted_entry, label, "");
                }
                else
                {
                    try archive.add(.archive_unreadable, label, name);
                }
                archive.entry_count += 1;
                // after a failure that did not move on, there is nothing more
                // to read
                if (checker.iter.cd_record_index == index_before)
                {
                    return;
                }
                continue;
            }
        );
        const entry = maybe_entry orelse break;
        archive.entry_count += 1;
        try archive.check_entry(entry);
    }

    try archive.check_whole();
}

/// The state while the entries of one archive are checked.
const Archive = struct {
    scratch: std.mem.Allocator,
    problems: *std.ArrayList(Problem),
    file_reader: *std.Io.File.Reader,
    file_size: u64,
    names: @TypeOf(content_names(.tlz)),
    /// Entries visited so far, including those that could not be read.
    entry_count: usize = 0,
    /// Index (0-based) of `version.txt`, if seen.
    maybe_version_index: ?usize = null,
    /// Index of the (first) content entry, if seen.
    maybe_content_index: ?usize = null,
    content_count: usize = 0,
    /// The declared sizes of the entries seen so far, added up.
    declared_size: u64 = 0,
    /// Lower-cased media names seen.
    media_names: std.StringHashMapUnmanaged(void) = .empty,

    fn add(
        self: *Archive,
        code: Code,
        entry: []const u8,
        detail: []const u8,
    ) !void
    {
        try self.problems.append(
            self.scratch,
            .{ .code = code, .entry = entry, .detail = detail },
        );
    }

    fn entry_label(
        self: *Archive,
        number: usize,
    ) ![]const u8
    {
        return try std.fmt.allocPrint(self.scratch, "entry #{d}", .{number});
    }

    fn classify(
        self: *Archive,
        name: []const u8,
    ) EntryKind
    {
        if (std.mem.eql(u8, name, bundle_utils.BUNDLE_VERSION_FILE))
        {
            return .version;
        }
        for (self.names.right)
            |content_name|
        {
            if (std.mem.eql(u8, name, content_name))
            {
                return .content;
            }
        }
        for (self.names.other)
            |content_name|
        {
            if (std.mem.eql(u8, name, content_name))
            {
                return .wrong_content;
            }
        }
        const media_prefix = bundle_utils.BUNDLE_DIR_NAME ++ "/";
        if (std.mem.startsWith(u8, name, media_prefix))
        {
            return .media;
        }
        return .other;
    }

    /// Check one entry: its name, kind and position, and how it is stored.
    fn check_entry(
        self: *Archive,
        entry: zip.Iterator.Entry,
    ) !void
    {
        const index = self.entry_count - 1;
        const label = try self.entry_label(self.entry_count);
        if (!bundle.offsets_in_bounds(entry, self.file_size))
        {
            return self.add(
                .entry_data_unreadable,
                label,
                "its headers are outside the file",
            );
        }

        // the name as stored (not through `getFilename`, which rejects
        // some entries before they can be classified)
        const raw_name = try self.scratch.alloc(u8, entry.filename_len);
        {
            self.file_reader.seekTo(
                entry.header_zip_offset
                + @sizeOf(zip.CentralDirectoryFileHeader),
            )
            catch |err| {
                return self.add(
                    .entry_data_unreadable,
                    label,
                    @errorName(err),
                );
            };
            self.file_reader.interface.readSliceAll(raw_name)
            catch |err| {
                return self.add(
                    .entry_data_unreadable,
                    label,
                    @errorName(err),
                );
            };
        }
        if (bundle.name_problem(raw_name))
            |reason|
        {
            return self.add(.bad_entry_name, label, reason);
        }
        const entry_name = raw_name;

        if (entry_name[entry_name.len - 1] == '/')
        {
            return self.add(.directory_entry, entry_name, "");
        }

        switch (self.classify(entry_name)) {
            .version => {
                if (self.maybe_version_index == null)
                {
                    self.maybe_version_index = index;
                }
                else
                {
                    try self.add(.duplicate_entry, entry_name, "");
                }
            },
            .content => {
                self.content_count += 1;
                if (self.maybe_content_index == null)
                {
                    self.maybe_content_index = index;
                }
                else
                {
                    try self.add(.multiple_content_entries, entry_name, "");
                }
            },
            .wrong_content => {
                try self.add(.wrong_content_kind, entry_name, "");
            },
            .media => {
                const media_name = entry_name[(
                    bundle_utils.BUNDLE_DIR_NAME ++ "/"
                ).len..];
                if (std.mem.findScalar(u8, media_name, '/') != null)
                {
                    try self.add(.media_subdirectory, entry_name, "");
                }
                const key = try std.ascii.allocLowerString(
                    self.scratch,
                    media_name,
                );
                const slot = try self.media_names.getOrPut(self.scratch, key);
                if (slot.found_existing)
                {
                    try self.add(.duplicate_media_name, entry_name, "");
                }
            },
            .other => try self.add(.unexpected_entry, entry_name, ""),
        }

        try self.check_storage(entry, entry_name);
    }

    /// How an entry is stored: method, sizes, extra fields, comment and
    /// CRC.
    fn check_storage(
        self: *Archive,
        entry: zip.Iterator.Entry,
        entry_name: []const u8,
    ) !void
    {
        // the headers' own fields
        const central = (
            self.read_struct(
                zip.CentralDirectoryFileHeader,
                entry.header_zip_offset,
            )
            catch |err| {
                return self.add(
                    .entry_data_unreadable,
                    entry_name,
                    @errorName(err),
                );
            }
        );
        const local = (
            self.read_struct(
                zip.LocalFileHeader,
                entry.file_offset,
            )
            catch |err| {
                return self.add(
                    .entry_data_unreadable,
                    entry_name,
                    @errorName(err),
                );
            }
        );
        if (
            central.extra_len != 0
            or local.extra_len != 0
        )
        {
            try self.add(.extra_field, entry_name, "");
        }
        if (central.comment_len != 0)
        {
            try self.add(.entry_comment, entry_name, "");
        }

        if (entry.compression_method != .store)
        {
            return self.add(
                .compressed_entry,
                entry_name,
                try std.fmt.allocPrint(
                    self.scratch,
                    "method {d}",
                    .{@intFromEnum(entry.compression_method)},
                ),
            );
        }
        if (entry.compressed_size != entry.uncompressed_size)
        {
            return self.add(
                .size_mismatch,
                entry_name,
                try std.fmt.allocPrint(
                    self.scratch,
                    "compressed {d}, uncompressed {d}",
                    .{ entry.compressed_size, entry.uncompressed_size },
                ),
            );
        }

        // Stored data is not shared between entries in a conforming bundle,
        // so the entries' sizes add up to at most the file's.  Checking
        // the data of entries that share it would take as long as the
        // sum of their sizes, which a small file can make very large.
        self.declared_size +|= entry.uncompressed_size;
        if (self.declared_size > self.file_size)
        {
            return self.add(.overlapping_entries, entry_name, "");
        }

        // the data, streamed through a CRC32
        var hash_buf: [4096]u8 = undefined;
        var hashing: std.Io.Writer.Hashing(std.hash.Crc32) = .initHasher(
            .init(),
            &hash_buf,
        );
        entry.extractTo(self.file_reader, &hashing.writer)
        catch |err| {
            return self.add(
                .entry_data_unreadable,
                entry_name,
                @errorName(err),
            );
        };
        try hashing.writer.flush();
        const crc32 = hashing.hasher.final();
        if (crc32 != entry.crc32)
        {
            try self.add(
                .crc_mismatch,
                entry_name,
                try std.fmt.allocPrint(
                    self.scratch,
                    "stored {x:0>8}, data {x:0>8}",
                    .{ entry.crc32, crc32 },
                ),
            );
        }
    }

    /// A header struct at `offset`.
    fn read_struct(
        self: *Archive,
        comptime T: type,
        offset: u64,
    ) !T
    {
        try self.file_reader.seekTo(offset);
        return try self.file_reader.interface.takeStruct(T, .little);
    }

    /// An entry index for a message, or "none".
    fn index_text(
        self: *Archive,
        maybe_index: ?usize,
    ) ![]const u8
    {
        const index = maybe_index orelse return "none";
        return try std.fmt.allocPrint(self.scratch, "{d}", .{index});
    }

    /// What only the whole archive shows: the entries present and their
    /// order.
    fn check_whole(
        self: *Archive,
    ) !void
    {
        if (self.maybe_version_index == null)
        {
            try self.add(.missing_version_entry, "", "");
        }
        if (self.content_count == 0)
        {
            try self.add(.missing_content_entry, "", "");
        }
        const version_ok = (self.maybe_version_index orelse 0) == 0;
        const content_ok = (self.maybe_content_index orelse 1) == 1;
        if (
            !version_ok
            or !content_ok
        )
        {
            try self.add(
                .entry_order,
                "",
                try std.fmt.allocPrint(
                    self.scratch,
                    "version.txt at {s}, content at {s}; expected 0 and 1",
                    .{
                        try self.index_text(self.maybe_version_index),
                        try self.index_text(self.maybe_content_index),
                    },
                ),
            );
        }
    }
};

// ----------------------------------------------------------------------------
// Tests
// ----------------------------------------------------------------------------

const test_output = @import("test_output");
const zip_builder = @import("zip_builder.zig");

/// Test helper: lint `bytes` as a bundle of `bundle_format`.
fn lint_bytes(
    allocator: std.mem.Allocator,
    bytes: []const u8,
    bundle_format: format_m.FileFormat,
) !Report
{
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [test_output.MAX_PATH_BYTES]u8 = undefined;
    const path = try test_output.tmp_file_path(&tmp, &path_buf, "lint.zip");
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = bytes });
    return try lint_file(allocator, io, path, bundle_format);
}

/// Test helper: the problems of `report` have exactly the codes `expected`
/// (each at least once).
fn expect_codes(
    report: Report,
    expected: []const Code,
) !void
{
    for (report.problems)
        |problem|
    {
        if (std.mem.findScalar(Code, expected, problem.code) == null)
        {
            std.debug.print(
                "unexpected {t} ({s}: {s})\n",
                .{ problem.code, problem.entry, problem.detail },
            );
            return error.TestUnexpectedProblem;
        }
    }
    for (expected)
        |code|
    {
        for (report.problems)
            |problem|
        {
            if (problem.code == code)
            {
                break;
            }
        }
        else
        {
            std.debug.print("missing {t}\n", .{code});
            return error.TestMissingProblem;
        }
    }
}

const A255: [255]u8 = @splat('a');
const A256: [256]u8 = @splat('a');
/// 1024 bytes of short components: one more than the longest name.
const LONG_PATH: [1024]u8 = blk: {
    var bytes: [1024]u8 = @splat('a');
    var at: usize = 9;
    while (at < bytes.len)
    {
        bytes[at] = '/';
        at += 10;
    }
    break :blk bytes;
};

const TestEntry = zip_builder.ZipBuilder.Entry;
const V: TestEntry = .{ .name = "version.txt", .data = "1.0.0" };
const C: TestEntry = .{ .name = "content.tla", .data = "content" };
const M: TestEntry = .{ .name = "media/a.png", .data = "png" };

/// A bundle of `entries`.
fn test_archive(
    allocator: std.mem.Allocator,
    entries: []const TestEntry,
    archive_comment: []const u8,
) ![]u8
{
    var builder: zip_builder.ZipBuilder = .init(allocator);
    defer builder.deinit();
    builder.archive_comment = archive_comment;
    for (entries)
        |entry|
    {
        _ = try builder.add(entry);
    }
    return try builder.finish(allocator);
}

test "bundle_lint: bundles written by the library conform"
{
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    var root = try adapter.read_from_file(
        allocator,
        io,
        "test_files/simple_cut_with_media.tla",
        .{},
    );
    defer root.deinit(allocator);

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [test_output.MAX_PATH_BYTES]u8 = undefined;
    const path = try test_output.tmp_file_path(&tmp, &path_buf, "w.tlz");

    for ([_]bundle_utils.BundleFormat{ .tla, .tlb })
        |content_format|
    {
        try bundle.write_to_file(
            allocator,
            io,
            root,
            path,
            .tlz,
            .{
                .maybe_bundle_options = .{
                    .content_format = content_format,
                    .media_policy = .missing_if_not_file,
                    .maybe_media_base_dir = "test_files",
                },
            },
        );
        var report = try lint_file(allocator, io, path, .tlz);
        defer report.deinit();
        try std.testing.expectEqual(0, report.problems.len);
        try std.testing.expectEqual(null, report.reader.maybe_error_name);
        try std.testing.expect(report.is_conforming());
    }
}

test "bundle_lint: each rule is reported"
{
    const allocator = std.testing.allocator;

    const Case = struct {
        entries: []const TestEntry,
        expected: []const Code,
        format: format_m.FileFormat = .tlz,
        archive_comment: []const u8 = "",
    };
    const cases = [_]Case{
        // conforming (structure only: the content is not a real timeline)
        .{ .entries = &.{ V, C, M }, .expected = &.{} },
        .{ .entries = &.{ V, C }, .expected = &.{} },
        .{
            .entries = &.{
                V,
                .{ .name = "content.tlca", .data = "content" },
            },
            .format = .tlcz,
            .expected = &.{},
        },
        // which entries
        .{ .entries = &.{ V, M }, .expected = &.{.missing_content_entry} },
        .{
            .entries = &.{ C, M },
            .expected = &.{ .missing_version_entry, .entry_order },
        },
        .{
            .entries = &.{
                V,
                C,
                .{ .name = "content.tlb", .data = "content" },
            },
            .expected = &.{.multiple_content_entries},
        },
        .{
            .entries = &.{
                V,
                C,
                .{ .name = "content.tlca", .data = "content" },
            },
            .expected = &.{.wrong_content_kind},
        },
        .{
            .entries = &.{ V, .{ .name = "content.tla", .data = "x" } },
            .format = .tlcz,
            .expected = &.{ .wrong_content_kind, .missing_content_entry },
        },
        .{ .entries = &.{ V, C, V }, .expected = &.{.duplicate_entry} },
        .{
            .entries = &.{ V, C, .{ .name = "notes.txt", .data = "n" } },
            .expected = &.{.unexpected_entry},
        },
        .{
            .entries = &.{ V, C, .{ .name = "media/", .data = "" } },
            .expected = &.{.directory_entry},
        },
        .{
            .entries = &.{ V, C, .{ .name = "media/a/b.png", .data = "p" } },
            .expected = &.{.media_subdirectory},
        },
        .{
            .entries = &.{
                V,
                C,
                .{ .name = "media/A.PNG", .data = "p" },
                .{ .name = "media/a.png", .data = "p" },
            },
            .expected = &.{.duplicate_media_name},
        },
        .{
            .entries = &.{ V, C, .{ .name = "../escape.txt", .data = "e" } },
            .expected = &.{.bad_entry_name},
        },
        .{
            .entries = &.{ V, C, .{ .name = "/abs.txt", .data = "e" } },
            .expected = &.{.bad_entry_name},
        },
        .{
            .entries = &.{ V, C, .{ .name = "media/a\x00b", .data = "e" } },
            .expected = &.{.bad_entry_name},
        },
        .{
            .entries = &.{ V, C, .{ .name = "media/./a.png", .data = "e" } },
            .expected = &.{.bad_entry_name},
        },
        .{
            .entries = &.{ V, C, .{ .name = "media//a.png", .data = "e" } },
            .expected = &.{.bad_entry_name},
        },
        .{
            .entries = &.{ V, C, .{ .name = "media/a\\b.png", .data = "e" } },
            .expected = &.{.bad_entry_name},
        },
        .{
            .entries = &.{
                V,
                C,
                .{ .name = "media/" ++ A256, .data = "e" },
            },
            .expected = &.{.bad_entry_name},
        },
        .{
            .entries = &.{ V, C, .{ .name = &LONG_PATH, .data = "e" } },
            .expected = &.{.bad_entry_name},
        },
        // order
        .{ .entries = &.{ C, V, M }, .expected = &.{.entry_order} },
        .{ .entries = &.{ V, M, C }, .expected = &.{.entry_order} },
        // how entries are stored
        .{
            .entries = &.{
                V,
                C,
                .{ .name = "media/a.png", .data = "png", .method = .deflate },
            },
            .expected = &.{.compressed_entry},
        },
        // an unknown method does not hide the entry
        .{
            .entries = &.{
                .{
                    .name = "version.txt",
                    .data = "1.0.0",
                    .method = @enumFromInt(12),
                },
                C,
            },
            .expected = &.{.compressed_entry},
        },
        // the local header must agree with the central directory's
        .{
            .entries = &.{
                V,
                C,
                .{
                    .name = "media/a.png",
                    .data = "png",
                    .maybe_local_mod_time = 5,
                },
            },
            .expected = &.{.entry_data_unreadable},
        },
        .{
            .entries = &.{
                V,
                C,
                .{ .name = "media/a.png", .data = "png", .encrypted = true },
            },
            .expected = &.{.encrypted_entry},
        },
        .{
            .entries = &.{
                V,
                C,
                .{
                    .name = "media/a.png",
                    .data = "png",
                    .maybe_uncompressed_size = 4,
                },
            },
            .expected = &.{.size_mismatch},
        },
        .{
            .entries = &.{
                V,
                C,
                .{
                    .name = "media/a.png",
                    .data = "png",
                    .maybe_crc32 = 0xdeadbeef,
                },
            },
            .expected = &.{.crc_mismatch},
        },
        .{
            .entries = &.{
                V,
                C,
                .{ .name = "media/a.png", .data = "png", .extra = "ab" },
            },
            .expected = &.{.extra_field},
        },
        .{
            .entries = &.{
                V,
                C,
                .{ .name = "media/a.png", .data = "png", .comment = "c" },
            },
            .expected = &.{.entry_comment},
        },
        .{
            .entries = &.{ V, C },
            .archive_comment = "comment",
            .expected = &.{.archive_comment},
        },
        // every violation is reported, not only the first
        .{
            .entries = &.{
                C,
                V,
                .{ .name = "notes.txt", .data = "n", .extra = "ab" },
                .{
                    .name = "media/a.png",
                    .data = "png",
                    .maybe_crc32 = 1,
                },
            },
            .archive_comment = "comment",
            .expected = &.{
                .entry_order,
                .unexpected_entry,
                .extra_field,
                .crc_mismatch,
                .archive_comment,
            },
        },
    };
    for (cases, 0..)
        |case, index|
    {
        const bytes = try test_archive(
            allocator,
            case.entries,
            case.archive_comment,
        );
        defer allocator.free(bytes);
        var report = try lint_bytes(allocator, bytes, case.format);
        defer report.deinit();
        expect_codes(report, case.expected)
        catch |err| {
            std.debug.print("case {d}\n", .{index});
            return err;
        };
    }
}

test "bundle_lint: damaged archives are reported, never crash"
{
    const allocator = std.testing.allocator;

    const bytes = try test_archive(allocator, &.{ V, C, M }, "");
    defer allocator.free(bytes);

    // no end record, or a truncated central directory: nothing to read
    for (0..bytes.len)
        |len|
    {
        var report = try lint_bytes(allocator, bytes[0..len], .tlz);
        defer report.deinit();
        try std.testing.expect(report.problems.len > 0);
        try std.testing.expect(report.reader.maybe_error_name != null);
    }

    // a local header that is not one
    {
        const damaged = try allocator.dupe(u8, bytes);
        defer allocator.free(damaged);
        // the second entry's local header starts after the first entry
        const second = @sizeOf(zip.LocalFileHeader) + V.name.len + V.data.len;
        damaged[second] = 'X';
        var report = try lint_bytes(allocator, damaged, .tlz);
        defer report.deinit();
        try expect_codes(report, &.{.entry_data_unreadable});
    }
}

test "bundle_lint: ZIP64 structures are reported"
{
    const allocator = std.testing.allocator;

    var builder: zip_builder.ZipBuilder = .init(allocator);
    defer builder.deinit();
    _ = try builder.add(V);
    _ = try builder.add(C);

    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    const cd_offset: u64 = builder.entries.written().len;
    const cd_size: u64 = builder.central.written().len;
    try out.writer.writeAll(builder.entries.written());
    try out.writer.writeAll(builder.central.written());
    const record64_offset: u64 = out.written().len;
    try out.writer.writeStruct(
        zip.EndRecord64{
            .signature = zip.end_record64_sig,
            .end_record_size = @sizeOf(zip.EndRecord64) - 12,
            .version_made_by = 45,
            .version_needed_to_extract = 45,
            .disk_number = 0,
            .central_directory_disk_number = 0,
            .record_count_disk = 2,
            .record_count_total = 2,
            .central_directory_size = cd_size,
            .central_directory_offset = cd_offset,
        },
        .little,
    );
    try out.writer.writeStruct(
        zip.EndLocator64{
            .signature = zip.end_locator64_sig,
            .zip64_disk_count = 0,
            .record_file_offset = record64_offset,
            .total_disk_count = 1,
        },
        .little,
    );
    try out.writer.writeStruct(
        zip.EndRecord{
            .signature = zip.end_record_sig,
            .disk_number = 0,
            .central_directory_disk_number = 0,
            .record_count_disk = 0xFFFF,
            .record_count_total = 0xFFFF,
            .central_directory_size = 0xFFFFFFFF,
            .central_directory_offset = 0xFFFFFFFF,
            .comment_len = 0,
        },
        .little,
    );

    var report = try lint_bytes(allocator, out.written(), .tlz);
    defer report.deinit();
    try expect_codes(report, &.{.zip64});
}

test "bundle_lint: the reader's verdict is reported separately"
{
    const allocator = std.testing.allocator;

    // conforming structure, but the reader rejects the version and the
    // content
    {
        const bytes = try test_archive(
            allocator,
            &.{ .{ .name = "version.txt", .data = "2.0.0" }, C },
            "",
        );
        defer allocator.free(bytes);
        var report = try lint_bytes(allocator, bytes, .tlz);
        defer report.deinit();
        try std.testing.expectEqual(0, report.problems.len);
        try std.testing.expectEqualStrings(
            "UnsupportedVersion",
            report.reader.maybe_error_name.?,
        );
        try std.testing.expect(!report.is_conforming());
    }

    // a content that does not parse: the position is reported
    {
        const bytes = try test_archive(
            allocator,
            &.{ V, .{ .name = "content.tla", .data = "\n.name = @@@,\n" } },
            "",
        );
        defer allocator.free(bytes);
        var report = try lint_bytes(allocator, bytes, .tlz);
        defer report.deinit();
        try std.testing.expectEqual(0, report.problems.len);
        try std.testing.expect(report.reader.maybe_error_name != null);
    }

    // every code has a description
    inline for (@typeInfo(Code).@"enum".field_names)
        |name|
    {
        try std.testing.expect(
            @field(Code, name).description().len > 0,
        );
    }
}

test "bundle_lint: names are checked like the reader checks them"
{
    const allocator = std.testing.allocator;

    // a component of 255 bytes is the longest, and a name of 1023 bytes
    // (which, outside media/, is unexpected but not a bad name)
    const Case = struct { []const u8, []const Code };
    for (
        [_]Case{
            .{ "media/" ++ A255, &.{} },
            .{ "media/a b.png", &.{} },
            .{ LONG_PATH[0..1023], &.{.unexpected_entry} },
        },
    ) |case|
    {
        const bytes = try test_archive(
            allocator,
            &.{ V, C, .{ .name = case[0], .data = "e" } },
            "",
        );
        defer allocator.free(bytes);
        var report = try lint_bytes(allocator, bytes, .tlz);
        defer report.deinit();
        try expect_codes(report, case[1]);
    }
}

test "bundle_lint: entries that share data are not checked again"
{
    const allocator = std.testing.allocator;

    var builder: zip_builder.ZipBuilder = .init(allocator);
    defer builder.deinit();
    _ = try builder.add(V);
    _ = try builder.add(C);
    const data: [64 * 1024]u8 = @splat('x');
    const shared = try builder.add(.{ .name = "media/m000", .data = &data });
    // central directory entries for the same bytes: without a limit the
    // data is hashed once per entry
    for (1..1000)
        |index|
    {
        var name_buf: [16]u8 = undefined;
        _ = try builder.add(
            .{
                .name = try std.fmt.bufPrint(
                    &name_buf,
                    "media/m{d:0>3}",
                    .{index},
                ),
                .data = &data,
                .maybe_shared_offset = shared,
            },
        );
    }
    const bytes = try builder.finish(allocator);
    defer allocator.free(bytes);

    var report = try lint_bytes(allocator, bytes, .tlz);
    defer report.deinit();
    try expect_codes(report, &.{.overlapping_entries});
    // reported on the entry that crosses the file's size, not on each
    try std.testing.expect(report.problems.len > 0);
    try std.testing.expectEqualStrings(
        "media/m001",
        report.problems[0].entry,
    );
}

test "bundle_lint: offsets outside the file are reported, never followed"
{
    const allocator = std.testing.allocator;

    // a ZIP64 end record locator pointing at 2^63 and beyond
    for ([_]u64{ 0x8000_0000_0000_0000, 0xFFFF_FFFF_FFFF_FFF0 })
        |record_offset|
    {
        var builder: zip_builder.ZipBuilder = .init(allocator);
        defer builder.deinit();
        _ = try builder.add(V);
        _ = try builder.add(C);

        var out: std.Io.Writer.Allocating = .init(allocator);
        defer out.deinit();
        try out.writer.writeAll(builder.entries.written());
        try out.writer.writeAll(builder.central.written());
        try out.writer.writeStruct(
            zip.EndLocator64{
                .signature = zip.end_locator64_sig,
                .zip64_disk_count = 0,
                .record_file_offset = record_offset,
                .total_disk_count = 1,
            },
            .little,
        );
        try out.writer.writeStruct(
            zip.EndRecord{
                .signature = zip.end_record_sig,
                .disk_number = 0,
                .central_directory_disk_number = 0,
                .record_count_disk = 0xFFFF,
                .record_count_total = 0xFFFF,
                .central_directory_size = 0xFFFFFFFF,
                .central_directory_offset = 0xFFFFFFFF,
                .comment_len = 0,
            },
            .little,
        );
        var report = try lint_bytes(allocator, out.written(), .tlz);
        defer report.deinit();
        try expect_codes(report, &.{.archive_unreadable});
        try std.testing.expect(report.reader.maybe_error_name != null);
    }

    // a local header offset given in a ZIP64 extra field
    for ([_]u64{ 0x7FFF_FFFF_FFFF_FFF0, 0xFFFF_FFFF_FFFF_FFF0 })
        |local_offset|
    {
        const bytes = try test_archive(
            allocator,
            &.{
                V,
                C,
                .{
                    .name = "media/a.png",
                    .data = "png",
                    .maybe_zip64_local_offset = local_offset,
                },
            },
            "",
        );
        defer allocator.free(bytes);
        var report = try lint_bytes(allocator, bytes, .tlz);
        defer report.deinit();
        try expect_codes(report, &.{.entry_data_unreadable});
        try std.testing.expect(report.reader.maybe_error_name != null);
    }
}

test "bundle_lint: a central directory of the wrong size is reported"
{
    const allocator = std.testing.allocator;

    const bytes = try test_archive(allocator, &.{ V, C, M }, "");
    defer allocator.free(bytes);
    const damaged = try allocator.dupe(u8, bytes);
    defer allocator.free(damaged);
    // the end record's central directory size, one less
    const size_at = damaged.len - @sizeOf(zip.EndRecord) + 12;
    const size = std.mem.readInt(u32, damaged[size_at..][0..4], .little);
    std.mem.writeInt(u32, damaged[size_at..][0..4], size - 1, .little);

    var report = try lint_bytes(allocator, damaged, .tlz);
    defer report.deinit();
    // the entries are all found and checked: nothing else is reported,
    // and nothing is labelled as an entry that does not exist
    try expect_codes(report, &.{.archive_unreadable});
    try std.testing.expectEqualStrings("", report.problems[0].entry);
}

test "bundle_lint: an entry order problem says what is where"
{
    const allocator = std.testing.allocator;

    const bytes = try test_archive(allocator, &.{ C, M }, "");
    defer allocator.free(bytes);
    var report = try lint_bytes(allocator, bytes, .tlz);
    defer report.deinit();
    for (report.problems)
        |problem|
    {
        if (problem.code == .entry_order)
        {
            try std.testing.expectEqualStrings(
                "version.txt at none, content at 0; expected 0 and 1",
                problem.detail,
            );
            return;
        }
    }
    return error.TestMissingProblem;
}

test "bundle_lint: a directory is not a bundle"
{
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "d.tlz");
    var path_buf: [test_output.MAX_PATH_BYTES]u8 = undefined;
    const path = try test_output.tmp_file_path(&tmp, &path_buf, "d.tlz");
    try std.testing.expectError(
        error.IsDir,
        lint_file(allocator, io, path, .tlz),
    );
}
