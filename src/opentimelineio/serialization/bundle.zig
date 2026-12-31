//! TLZ/TLCZ Bundle - ZIP-based timeline and collection archive format
//!
//! TLZ files are ZIP archives containing:
//! - version.txt: Format version string
//! - content.tla or content.tlb: Timeline data
//! - media/: Directory containing media files (optional)
//!
//! TLCZ files are ZIP archives containing:
//! - version.txt: Format version string
//! - content.tlca or content.tlcb: Collection data
//! - media/: Directory containing media files (optional)
//!
//! Every entry is stored uncompressed (bundles hold timelines and media
//! that are already compact or compressed, and nothing is decompressed
//! when reading); a bundle with a compressed entry is rejected.
//!
//! Bundles are containers, not codecs: `read_from_file` and `write_to_file`
//! handle the ZIP archive and media, and encode or decode the content entry
//! through `adapter.read_handle` / `write_handle`.
//! When writing, relative media URIs are resolved against
//! `BundleOptions.maybe_media_base_dir`; the caller's data is not modified.

const std = @import("std");
const test_output = @import("test_output");
const zip = std.zip;

const utils = @import("bundle_utils.zig");
const schema = @import("../schema.zig");
const format_m = @import("format.zig");
const adapter = @import("adapter.zig");
const zip_builder = @import("zip_builder.zig");

// ----------------------------------------------------------------------------
// Error Types
// ----------------------------------------------------------------------------

pub const TlzError = error{
    /// No timeline content file found in archive
    NoContentFile,
    /// Invalid or missing version file
    InvalidVersion,
    /// Unsupported TLZ format version
    UnsupportedVersion,
    /// Not a valid TLZ/TLCZ bundle: the file may be a valid ZIP archive, but
    /// one a bundle must not be (a compressed or encrypted entry, an unsafe
    /// name, sizes that don't add up, ...) or that is corrupted or truncated
    InvalidTlzArchive,
    /// Media file not found on disk (error_if_not_file policy)
    MediaFileNotFound,
    /// Duplicate media basenames detected
    DuplicateBasename,
};

// ----------------------------------------------------------------------------
// Internal Types
// ----------------------------------------------------------------------------

/// Represents a file entry to be written to the ZIP archive
const ZipEntry = struct {
    /// Path within the archive (Unix-style)
    name: []const u8,
    /// File data (stored as is)
    data: []const u8,
    /// CRC32 of the data
    crc32: u32 = 0,
    /// Offset of local file header in archive
    local_header_offset: u32 = 0,
};

// ----------------------------------------------------------------------------
// Public API
// ----------------------------------------------------------------------------

/// Read a .tlz or .tlcz bundle.  The content entry is decoded with
/// `adapter.read_handle`, so the result owns its memory, honors `options`,
/// and is at the current schema version.
///
/// The archive is read with `std.zip`.  Every entry must be stored
/// uncompressed, so nothing is decompressed and only `version.txt` and the
/// content entry are read into memory.  Before anything is decoded or
/// extracted, every entry is checked (see `EntryChecker`): unsafe or
/// unusable names (absolute, with a `..`, `.` or empty component, a
/// backslash or a NUL byte, too long), declared sizes the data cannot hold
/// (and, together, more than the file's size, as a crafted archive can
/// make entries share data) and, when extracting, names that would
/// collide on disk.  Those, a compressed or encrypted entry, and any other
/// malformed archive are `error.InvalidTlzArchive`.  CRCs are not verified.
///
/// The bundle's `version.txt` must hold a version with the major version
/// this reader supports (`check_bundle_version`).  With
/// `options.maybe_extract_to_directory`, entries are extracted only after the
/// version has been checked and the content decoded, and existing files
/// are not overwritten (that fails with `error.PathAlreadyExists`).
///
/// Warning: if extraction itself fails partway (for example, the disk is
/// full), the files already written are not cleaned up.
pub fn read_from_file(
    allocator: std.mem.Allocator,
    io: std.Io,
    filepath: []const u8,
    bundle_format: format_m.FileFormat,
    options: format_m.ReadOptions,
) !adapter.CompositionItemHandle
{
    const bundle_desc = adapter.descriptor(bundle_format);
    std.debug.assert(bundle_desc.is_bundle);

    const file = try std.Io.Dir.cwd().openFile(io, filepath, .{});
    defer file.close(io);
    var reader_buf: [4096]u8 = undefined;
    var file_reader = file.reader(io, &reader_buf);

    var maybe_version: ?zip.Iterator.Entry = null;
    var maybe_content: ?zip.Iterator.Entry = null;
    var maybe_content_format: ?format_m.FileFormat = null;
    // content of the other kind (collection vs. timeline)
    var wrong_content_kind = false;

    {
        var checker: EntryChecker = try .init(
            allocator,
            &file_reader,
            options.maybe_extract_to_directory != null,
        );
        defer checker.deinit();

        var name_buf: [std.fs.max_path_bytes]u8 = undefined;
        while (try checker.next())
            |entry|
        {
            const name = (
                entry.getFilename(
                    &file_reader,
                    &name_buf,
                    .{},
                )
                catch |err| return archive_error(&file_reader, err)
            );
            try checker.check(entry, name);

            if (std.mem.eql(u8, name, utils.BUNDLE_VERSION_FILE))
            {
                maybe_version = entry;
            }
            else if (content_entry_format(name))
                |entry_format|
            {
                if (
                    adapter.descriptor(entry_format).is_collection
                    != bundle_desc.is_collection
                )
                {
                    wrong_content_kind = true;
                    continue;
                }
                maybe_content = entry;
                maybe_content_format = entry_format;
            }
        }
    }

    const version_entry = (
        maybe_version
        orelse {
            return TlzError.InvalidVersion;
        }
    );

    // the API defines that the version string has a maximum size in bytes.
    // a version entry can be less than the maximum (ie 1.0.0), and this check
    // rejects any version string that is larger than the maximum, before
    // decoding any data.
    //
    // Given that this check passes, the next block uses extractTo to write to
    // a buffer of MAX_VERSION_BYTES size.  Therefore, this check should
    // stay before the next block.
    if (version_entry.uncompressed_size > MAX_VERSION_BYTES)
    {
        return TlzError.InvalidVersion;
    }

    var version_buf: [MAX_VERSION_BYTES]u8 = undefined;
    var version_writer: std.Io.Writer = .fixed(&version_buf);
    version_entry.extractTo(&file_reader, &version_writer)
    catch |err| {
        return archive_error(&file_reader, err);
    };
    try check_bundle_version(version_writer.buffered());

    if (wrong_content_kind)
    {
        return TlzError.NoContentFile;
    }
    const content_entry = (
        maybe_content
        orelse {
            return TlzError.NoContentFile;
        }
    );

    // bounded: the checker limited the declared size, and `extractTo`
    // writes exactly that many bytes
    var content: std.Io.Writer.Allocating = .init(allocator);
    defer content.deinit();
    content_entry.extractTo(&file_reader, &content.writer)
    catch |err| {
        return switch (err) {
            // the only way writing to memory fails
            error.WriteFailed => error.OutOfMemory,
            else => archive_error(&file_reader, err),
        };
    };

    var content_reader: std.Io.Reader = .fixed(content.written());
    var result = try adapter.read_handle(
        allocator,
        &content_reader,
        maybe_content_format.?,
        options,
    );
    errdefer result.deinit(allocator);

    // only once the content has been read, so a bundle that fails to read
    // extracts nothing
    if (options.maybe_extract_to_directory)
        |extract_path|
    {
        const dir = try std.Io.Dir.cwd().openDir(io, extract_path, .{});
        defer dir.close(io);
        zip.extract(dir, &file_reader, .{})
        catch |err| {
            return archive_error(&file_reader, err);
        };
    }

    return result;
}

/// The longest entry name accepted, in bytes.  Fixed (not the platform's
/// path limit) so that a bundle is valid on every platform.
pub const MAX_ENTRY_NAME_BYTES = 1023;

/// The longest component of an entry name (between `/`) accepted.
pub const MAX_NAME_COMPONENT_BYTES = 255;

/// Why `name` cannot be the name of a bundle entry, or null if it can:
/// empty, too long, absolute, with a NUL byte or a backslash, or with an
/// empty, `.`, `..` or overlong component (a trailing `/`, of a directory
/// entry, is allowed).
pub fn name_problem(
    name: []const u8,
) ?[]const u8
{
    if (name.len == 0)
    {
        return "empty name";
    }
    if (name.len > MAX_ENTRY_NAME_BYTES)
    {
        return "name longer than 1023 bytes";
    }
    if (name[0] == '/')
    {
        return "absolute path";
    }
    if (std.mem.findScalar(u8, name, 0) != null)
    {
        return "NUL byte";
    }
    if (std.mem.findScalar(u8, name, '\\') != null)
    {
        return "backslash";
    }
    const path = (
        if (name[name.len - 1] == '/') name[0..name.len - 1] else name
    );
    var components = std.mem.splitScalar(u8, path, '/');
    while (components.next())
        |component|
    {
        if (component.len == 0)
        {
            return "empty path component";
        }
        if (std.mem.eql(u8, component, "."))
        {
            return "'.' component";
        }
        if (std.mem.eql(u8, component, ".."))
        {
            return "'..' component";
        }
        if (component.len > MAX_NAME_COMPONENT_BYTES)
        {
            return "component longer than 255 bytes";
        }
    }
    return null;
}

/// True if the entry's central directory header and local header lie
/// within a file of `file_size` bytes.  (`std.zip` seeks to offsets read
/// from the archive; one from a ZIP64 field can be 2^63 or more, which
/// the OS rejects with an error `std` treats as a bug.)
pub fn offsets_in_bounds(
    entry: zip.Iterator.Entry,
    file_size: u64,
) bool
{
    return (
        (entry.file_offset <= file_size -| @sizeOf(zip.LocalFileHeader))
        and (
            entry.header_zip_offset
            <= file_size -| @sizeOf(zip.CentralDirectoryFileHeader)
        )
    );
}

/// Check, before `std.zip.Iterator.init` uses it, that the ZIP64 end
/// record locator of the archive in `file_reader` (if it has one) points
/// into the file.  An offset of 2^63 or more would make `std` seek to an
/// offset the OS rejects, which `std` treats as a bug (a panic).
pub fn check_zip64_locator(
    file_reader: *std.Io.File.Reader,
    file_size: u64,
) !void
{
    const end_record = (
        zip.EndRecord.findFile(file_reader)
        catch |err| {
            return archive_error(file_reader, err);
        }
    );
    if (!end_record.need_zip64())
    {
        return;
    }
    const locator_end: u64 = (
        @as(u64, end_record.comment_len)
        + @sizeOf(zip.EndRecord)
        + @sizeOf(zip.EndLocator64)
    );
    if (locator_end > file_size)
    {
        return TlzError.InvalidTlzArchive;
    }
    file_reader.seekTo(file_size - locator_end)
    catch |err| {
        return archive_error(file_reader, err);
    };
    const locator = (
        file_reader.interface.takeStruct(
            zip.EndLocator64,
            .little,
        )
        catch |err| return archive_error(file_reader, err)
    );
    if (
        locator.record_file_offset > file_size
        or (file_size - locator.record_file_offset < @sizeOf(zip.EndRecord64))
    )
    {
        return TlzError.InvalidTlzArchive;
    }
}

/// Walks an archive's entries with `std.zip.Iterator`, adding the checks
/// `std.zip` leaves out, so that a hostile or broken archive is rejected
/// (`error.InvalidTlzArchive`) before anything is decoded or extracted
/// instead of crashing or failing partway through extraction.
pub const EntryChecker = struct {
    file_reader: *std.Io.File.Reader,
    iter: zip.Iterator,
    /// The name of the error `next` last mapped to `InvalidTlzArchive`
    /// (for reporting; `bundle_lint.zig` uses it).
    last_error_name: []const u8 = "",
    file_size: u64,
    /// The declared sizes of the entries seen so far, added up.
    total_size: u64 = 0,
    /// Holds `names`.
    arena: std.heap.ArenaAllocator,
    /// The paths seen so far (ASCII lower case, without a trailing `/`),
    /// if names are checked for collisions.
    maybe_names: ?std.StringHashMapUnmanaged(PathKind),

    const PathKind = enum { file, directory };

    /// Check the archive's layout and start at its first entry.  With
    /// `check_collisions`, names that would collide when extracted are
    /// rejected too.
    pub fn init(
        allocator: std.mem.Allocator,
        file_reader: *std.Io.File.Reader,
        check_collisions: bool,
    ) !EntryChecker
    {
        const file_size = (
            file_reader.getSize()
            catch |err| {
                return archive_error(file_reader, err);
            }
        );
        try check_zip64_locator(file_reader, file_size);
        const iter = (
            zip.Iterator.init(file_reader)
            catch |err| {
                return archive_error(file_reader, err);
            }
        );
        const end_record = (
            zip.EndRecord.findFile(file_reader)
            catch |err| {
                return archive_error(file_reader, err);
            }
        );

        // `std.zip` does not check that the central directory ends before
        // the end record (which `findFile` found at the end of the file)
        const end_record_offset = (
            file_size - @sizeOf(zip.EndRecord) - end_record.comment_len
        );
        const cd_end = (
            std.math.add(
                u64,
                iter.cd_zip_offset,
                iter.cd_size,
            )
            catch return TlzError.InvalidTlzArchive
        );
        if (cd_end > end_record_offset)
        {
            return TlzError.InvalidTlzArchive;
        }

        return .{
            .file_reader = file_reader,
            .iter = iter,
            .file_size = file_size,
            .arena = .init(allocator),
            .maybe_names = if (check_collisions) .empty else null,
        };
    }

    pub fn deinit(
        self: *EntryChecker,
    ) void
    {
        self.arena.deinit();
    }

    /// The next entry, or null after the last one.
    pub fn next(
        self: *EntryChecker,
    ) !?zip.Iterator.Entry
    {
        // `std.zip.Iterator.next` adds a central directory header's
        // lengths in a u16, which overflows (a panic) for a hostile
        // header, so check them first
        if (self.iter.cd_record_index < self.iter.cd_record_count)
        {
            const offset = (
                std.math.add(
                    u64,
                    self.iter.cd_zip_offset,
                    self.iter.cd_record_offset,
                )
                catch {
                    self.last_error_name = (
                        "central directory offset overflows"
                    );
                    return TlzError.InvalidTlzArchive;
                }
            );
            if (offset > self.file_size)
            {
                self.last_error_name = "central directory entry past the end";
                return TlzError.InvalidTlzArchive;
            }
            self.file_reader.seekTo(offset)
            catch |err| {
                self.last_error_name = @errorName(err);
                return archive_error(self.file_reader, err);
            };
            const header = (
                self.file_reader.interface.takeStruct(
                    zip.CentralDirectoryFileHeader,
                    .little,
                )
                catch |err| {
                    self.last_error_name = @errorName(err);
                    return archive_error(self.file_reader, err);
                }
            );
            const header_len = (
                @as(u32, @sizeOf(zip.CentralDirectoryFileHeader))
                + header.filename_len
                + header.extra_len
                + header.comment_len
            );
            if (header_len > std.math.maxInt(u16))
            {
                self.last_error_name = "header lengths exceed 65535";
                return TlzError.InvalidTlzArchive;
            }
        }
        return (
            self.iter.next()
            catch |err| {
                self.last_error_name = @errorName(err);
                return archive_error(self.file_reader, err);
            }
        );
    }

    /// Check an entry and its name (see `name_problem`).
    fn check(
        self: *EntryChecker,
        entry: zip.Iterator.Entry,
        name: []const u8,
    ) !void
    {
        if (
            !offsets_in_bounds(entry, self.file_size)
            or !sizes_possible(entry, self.file_size)
        )
        {
            return TlzError.InvalidTlzArchive;
        }
        // Stored data is not shared between entries in an honest archive,
        // so the entries' sizes add up to at most the file's.  A crafted
        // archive can have many central directory entries point at the
        // same bytes, which would extract to far more than the file holds.
        self.total_size +|= entry.uncompressed_size;
        if (self.total_size > self.file_size)
        {
            return TlzError.InvalidTlzArchive;
        }

        // names the file system would refuse, or that escape
        if (name_problem(name) != null)
        {
            return TlzError.InvalidTlzArchive;
        }
        const is_directory = name[name.len - 1] == '/';
        const path = if (is_directory) name[0..name.len - 1] else name;

        const names = if (self.maybe_names) |*names| names else return;
        // ASCII case-insensitively, as macOS and Windows compare names
        const arena = self.arena.allocator();
        const key = try std.ascii.allocLowerString(arena, path);

        // every parent is a directory (not a file seen before)
        var end: usize = 0;
        while (std.mem.findScalarPos(u8, key, end, '/'))
            |slash|
        {
            const parent = try names.getOrPut(arena, key[0..slash]);
            if (
                parent.found_existing
                and parent.value_ptr.* == .file
            )
            {
                return TlzError.InvalidTlzArchive;
            }
            parent.value_ptr.* = .directory;
            end = slash + 1;
        }

        // a file is not seen before at all; a directory not as a file
        const kind: PathKind = if (is_directory) .directory else .file;
        const slot = try names.getOrPut(arena, key);
        if (
            slot.found_existing
            and (
                kind == .file
                or slot.value_ptr.* == .file
            )
        )
        {
            return TlzError.InvalidTlzArchive;
        }
        slot.value_ptr.* = kind;
    }

    /// Whether the entry is stored uncompressed (anything else is not
    /// supported) and its declared size is possible: it is its data's
    /// size, which fits in the file.
    fn sizes_possible(
        entry: zip.Iterator.Entry,
        file_size: u64,
    ) bool
    {
        return (
            entry.compression_method == .store
            and entry.uncompressed_size == entry.compressed_size
            and entry.compressed_size <= file_size
        );
    }
};

/// `err`, or `error.InvalidTlzArchive` if it is one of the errors `std.zip`
/// raises for a malformed, unsupported or unsafe archive: its own
/// (`Zip...`), an unsupported compression method or a truncated read.  A
/// read failure is reported as the file reader's own error.  Other errors
/// (file system, allocation) pass through.
fn archive_error(
    file_reader: *const std.Io.File.Reader,
    err: anytype,
) (@TypeOf(err) || TlzError || std.Io.File.Reader.Error)
{
    const name = @errorName(err);
    if (std.mem.eql(u8, name, "ReadFailed"))
    {
        return file_reader.err orelse err;
    }
    if (
        std.mem.startsWith(u8, name, "Zip")
        or std.mem.eql(u8, name, "EndOfStream")
        or std.mem.eql(u8, name, "UnsupportedCompressionMethod")
    )
    {
        return TlzError.InvalidTlzArchive;
    }
    return err;
}

/// The major version of the bundle layout this reader understands.
const SUPPORTED_BUNDLE_MAJOR_VERSION: u32 = 1;

/// The longest `version.txt` accepted.
const MAX_VERSION_BYTES = 64;

/// Check a bundle's `version.txt`: `MAJOR.MINOR.PATCH`, three decimal
/// numbers (surrounding whitespace ignored).  Minor and patch changes to
/// the layout are additive, so any of them is accepted; another major
/// version, however large, is a layout this reader does not know
/// (`error.UnsupportedVersion`).  Anything else, including a `version.txt`
/// over `MAX_VERSION_BYTES`, is `error.InvalidVersion`.
fn check_bundle_version(
    text: []const u8,
) TlzError!void
{
    if (text.len > MAX_VERSION_BYTES)
    {
        return TlzError.InvalidVersion;
    }
    const trimmed = std.mem.trim(u8, text, &std.ascii.whitespace);
    var parts = std.mem.splitScalar(u8, trimmed, '.');
    const major = parts.next().?;
    const minor = parts.next() orelse return TlzError.InvalidVersion;
    const patch = parts.next() orelse return TlzError.InvalidVersion;
    if (parts.next() != null)
    {
        return TlzError.InvalidVersion;
    }
    // Each part must be plain decimal digits.  std has no "all digits"
    // check, and `std.fmt.parseInt` / `parseUnsigned` can't serve as one:
    // they accept `_` between digits (`"1_0"` is 10) and, for `parseInt`, a
    // leading sign, and they fail on overflow, which is fine for minor and
    // patch here.  If std gains a strict digits-only check or parser, it
    // can replace this loop.
    for ([_][]const u8{ major, minor, patch })
        |part|
    {
        if (
            part.len == 0
            or std.mem.findNone(u8, part, "0123456789") != null
        )
        {
            return TlzError.InvalidVersion;
        }
    }
    // a major version too large for a u32 is still another major version
    const major_number = (
        std.fmt.parseInt(u32, major, 10)
        catch {
            return TlzError.UnsupportedVersion;
        }
    );
    if (major_number != SUPPORTED_BUNDLE_MAJOR_VERSION)
    {
        return TlzError.UnsupportedVersion;
    }
}

/// Write a .tlz or .tlcz bundle.  The content entry is encoded with
/// `adapter.write_handle` in `options.maybe_bundle_options.content_format`.
///
/// Media references are resolved per `maybe_bundle_options.media_policy`;
/// found files are copied into media/ and their URIs rewritten in the bundled
/// content.  The tree under `handle` is unchanged afterwards.
pub fn write_to_file(
    allocator: std.mem.Allocator,
    io: std.Io,
    handle: adapter.CompositionItemHandle,
    filepath: []const u8,
    bundle_format: format_m.FileFormat,
    options: format_m.WriteOptions,
) !void
{
    const bundle_desc = adapter.descriptor(bundle_format);
    std.debug.assert(bundle_desc.is_bundle);

    const bundle_opts = (
        options.maybe_bundle_options
        orelse format_m.WriteOptions.BundleOptions{}
    );

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const arena_alloc = arena.allocator();

    const content_format: format_m.FileFormat = switch (
        bundle_opts.content_format
    )
    {
        .tla => if (bundle_desc.is_collection) .tlca else .tla,
        .tlb => if (bundle_desc.is_collection) .tlcb else .tlb,
    };
    const content_name = content_entry_name(content_format);

    // Media URIs are rewritten in place for encoding and restored on exit,
    // so the caller's data is unchanged afterwards.
    var restores: std.ArrayList(UriRestore) = .empty;
    defer for (restores.items)
        |restore|
    {
        restore.slot.* = restore.original;
    };

    var media_files: std.ArrayList(MediaFile) = .empty;

    if (bundle_opts.media_policy != .all_missing)
    {
        var collector: MediaCollector = .{
            .allocator = arena_alloc,
            .io = io,
            .media_files = &media_files,
            .restores = &restores,
            .policy = bundle_opts.media_policy,
            .maybe_base_dir = bundle_opts.maybe_media_base_dir,
        };
        try collector.walk(handle);
    }

    var content_writer: std.Io.Writer.Allocating = .init(arena_alloc);
    defer content_writer.deinit();
    try adapter.write_handle(
        arena_alloc,
        handle,
        &content_writer.writer,
        content_format,
        options,
    );
    const content_bytes = content_writer.written();

    if (bundle_opts.dryrun)
    {
        return;
    }

    var entries: std.ArrayList(ZipEntry) = .empty;
    try entries.append(
        arena_alloc,
        .{ .name = utils.BUNDLE_VERSION_FILE, .data = utils.BUNDLE_VERSION },
    );
    try entries.append(
        arena_alloc,
        .{ .name = content_name, .data = content_bytes },
    );
    for (media_files.items)
        |media|
    {
        try entries.append(
            arena_alloc,
            .{
                .name = try std.fmt.allocPrint(
                    arena_alloc,
                    "{s}/{s}",
                    .{ utils.BUNDLE_DIR_NAME, media.basename },
                ),
                .data = media.data,
            },
        );
    }

    const file = try std.Io.Dir.cwd().createFile(io, filepath, .{});
    defer file.close(io);

    var buf: [16 * 1024]u8 = undefined;
    var buffered = file.writer(io, &buf);
    try write_archive(&buffered.interface, entries.items);
    try buffered.end();
}

/// Write a ZIP archive of `entries` (stored, uncompressed) in order.  Only
/// each entry's name and data need to be set.
///
/// Modifies `entries`: each entry's `crc32` and `local_header_offset` are
/// overwritten with the values written (the central directory headers at
/// the end of the archive need them again).
fn write_archive(
    writer: *std.Io.Writer,
    entries: []ZipEntry,
) !void
{
    var offset: u32 = 0;
    for (entries)
        |*entry|
    {
        entry.crc32 = calculate_crc32(entry.data);
        entry.local_header_offset = offset;
        try write_local_file_header(writer, entry.*);
        try writer.writeAll(entry.data);
        offset += (
            @sizeOf(zip.LocalFileHeader)
            + @as(u32, @intCast(entry.name.len))
            + @as(u32, @intCast(entry.data.len))
        );
    }

    var cd_size: u32 = 0;
    for (entries)
        |entry|
    {
        try write_central_directory_header(writer, entry);
        cd_size += (
            @sizeOf(zip.CentralDirectoryFileHeader)
            + @as(u32, @intCast(entry.name.len))
        );
    }

    try write_end_record(writer, @intCast(entries.len), cd_size, offset);
}

/// The format of a bundle content entry, or null if `filename` is not one.
fn content_entry_format(
    filename: []const u8,
) ?format_m.FileFormat
{
    const names = .{
        .{ utils.BUNDLE_CONTENT_TLA, format_m.FileFormat.tla },
        .{ utils.BUNDLE_CONTENT_TLB, format_m.FileFormat.tlb },
        .{ utils.BUNDLE_CONTENT_TLCA, format_m.FileFormat.tlca },
        .{ utils.BUNDLE_CONTENT_TLCB, format_m.FileFormat.tlcb },
    };
    inline for (names)
        |entry|
    {
        if (std.mem.eql(u8, filename, entry[0]))
        {
            return entry[1];
        }
    }
    return null;
}

/// The bundle entry name for content in `format`.
fn content_entry_name(
    format: format_m.FileFormat,
) []const u8
{
    return switch (format) {
        .tla => utils.BUNDLE_CONTENT_TLA,
        .tlb => utils.BUNDLE_CONTENT_TLB,
        .tlca => utils.BUNDLE_CONTENT_TLCA,
        .tlcb => utils.BUNDLE_CONTENT_TLCB,
        .tlz, .tlcz, .otio => unreachable,
    };
}

/// Media file entry for bundling
const MediaFile = struct {
    /// Original URI from the timeline
    source_uri: []const u8,
    /// Path on disk to the actual file
    disk_path: []const u8,
    /// Basename for the media/ directory
    basename: []const u8,
    /// File contents (loaded when bundling)
    data: []const u8,
};

/// A URI field rewritten for bundling, and the value to restore.
const UriRestore = struct {
    slot: *[]const u8,
    original: []const u8,
};

/// Walks a schema tree, loads referenced media files and rewrites
/// their URIs to point into media/, recording each rewrite for restoration.
const MediaCollector = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    media_files: *std.ArrayList(MediaFile),
    restores: *std.ArrayList(UriRestore),
    policy: utils.MediaReferencePolicy,
    maybe_base_dir: ?[]const u8,

    fn walk(
        self: *@This(),
        handle: adapter.CompositionItemHandle,
    ) anyerror!void
    {
        switch (handle) {
            .clip => |clip| try self.walk_clip(clip),
            .gap => {},
            .track => |track| try self.walk_children(track.children),
            .stack => |stack| try self.walk_children(stack.children),
            .warp => |warp| try self.walk(warp.child),
            .transition => |transition| {
                try self.walk_children(transition.container.children);
            },
            .timeline => |timeline| {
                try self.walk_children(timeline.tracks.children);
            },
            .collection => |collection| {
                try self.walk_children(collection.children);
            },
        }
    }

    fn walk_children(
        self: *@This(),
        children: []const adapter.CompositionItemHandle,
    ) anyerror!void
    {
        for (children)
            |child|
        {
            try self.walk(child);
        }
    }

    fn walk_clip(
        self: *@This(),
        clip: *schema.Clip,
    ) !void
    {
        if (clip.media.data_reference == .uri)
        {
            const uri = clip.media.data_reference.uri.target_uri;

            // Skip non-file URIs
            if (std.mem.startsWith(u8, uri, "file:///"))
            {
                // Skip absolute file:/// URIs that don't exist locally
                // These are typically placeholders
            }
            else if (
                !std.mem.startsWith(u8, uri, "http://")
                and !std.mem.startsWith(u8, uri, "https://")
            )
            {
                // Relative path - try to resolve it
                const disk_path = (
                    if (self.maybe_base_dir)
                        |base_dir|
                        try std.fs.path.join(
                            self.allocator,
                            &.{ base_dir, uri },
                        )
                    else
                        uri
                );

                // Check if file exists
                const file_exists = blk: {
                    std.Io.Dir.cwd().access(self.io, disk_path, .{})
                    catch {
                        break :blk false;
                    };
                    break :blk true;
                };

                if (file_exists)
                {
                    // Read the file
                    const file = (
                        try std.Io.Dir.cwd().openFile(
                            self.io,
                            disk_path,
                            .{},
                        )
                    );
                    defer file.close(self.io);

                    var media_read_buf: [4096]u8 = undefined;
                    var file_reader = file.reader(self.io, &media_read_buf);
                    const data = try file_reader.interface.allocRemaining(
                        self.allocator,
                        .unlimited,
                    );
                    const basename = utils.get_basename(uri);

                    // Add to media files list
                    try self.media_files.append(
                        self.allocator,
                        .{
                            .source_uri = uri,
                            .disk_path = disk_path,
                            .basename = basename,
                            .data = data,
                        },
                    );

                    // Point the URI at the media/ directory; restored after
                    // the bundle is written.
                    try self.restores.append(
                        self.allocator,
                        .{
                            .slot = &clip.media.data_reference.uri.target_uri,
                            .original = uri,
                        },
                    );
                    clip.media.data_reference.uri.target_uri = (
                        try std.fmt.allocPrint(
                            self.allocator,
                            "{s}/{s}",
                            .{ utils.BUNDLE_DIR_NAME, basename },
                        )
                    );
                }
                else if (self.policy == .error_if_not_file)
                {
                    return TlzError.MediaFileNotFound;
                }
                // missing_if_not_file: leave as-is
            }
        }
    }
};

// ----------------------------------------------------------------------------
// ZIP Writing Helpers
// ----------------------------------------------------------------------------

/// Calculate CRC32 checksum for data (ZIP uses CRC-32/ISO-HDLC)
fn calculate_crc32(
    data: []const u8,
) u32
{
    return std.hash.Crc32.hash(data);
}

/// Write a local file header to the output
fn write_local_file_header(
    writer: anytype,
    entry: ZipEntry,
) !void
{
    // Local file header signature
    try writer.writeAll(&zip.local_file_header_sig);

    // Version needed to extract (2.0)
    try writer.writeInt(u16, 20, .little);

    // General purpose bit flag (no flags)
    try writer.writeInt(u16, 0, .little);

    // Compression method (0 = store)
    try writer.writeInt(u16, 0, .little);

    // Last mod file time (use fixed value for reproducibility)
    try writer.writeInt(u16, 0, .little);

    // Last mod file date (use fixed value for reproducibility)
    try writer.writeInt(u16, 0, .little);

    // CRC-32
    try writer.writeInt(u32, entry.crc32, .little);

    // Compressed size and uncompressed size (the same: stored)
    const size: u32 = @intCast(entry.data.len);
    try writer.writeInt(u32, size, .little);
    try writer.writeInt(u32, size, .little);

    // File name length
    const name_len: u16 = @intCast(entry.name.len);
    try writer.writeInt(u16, name_len, .little);

    // Extra field length (none)
    try writer.writeInt(u16, 0, .little);

    // File name
    try writer.writeAll(entry.name);
}

/// Write a central directory file header
fn write_central_directory_header(
    writer: anytype,
    entry: ZipEntry,
) !void
{
    // Central directory file header signature
    try writer.writeAll(&zip.central_file_header_sig);

    // Version made by (2.0, Unix)
    try writer.writeInt(u16, 0x0314, .little);

    // Version needed to extract (2.0)
    try writer.writeInt(u16, 20, .little);

    // General purpose bit flag
    try writer.writeInt(u16, 0, .little);

    // Compression method (0 = store)
    try writer.writeInt(u16, 0, .little);

    // Last mod file time
    try writer.writeInt(u16, 0, .little);

    // Last mod file date
    try writer.writeInt(u16, 0, .little);

    // CRC-32
    try writer.writeInt(u32, entry.crc32, .little);

    // Compressed size and uncompressed size (the same: stored)
    const size: u32 = @intCast(entry.data.len);
    try writer.writeInt(u32, size, .little);
    try writer.writeInt(u32, size, .little);

    // File name length
    const name_len: u16 = @intCast(entry.name.len);
    try writer.writeInt(u16, name_len, .little);

    // Extra field length
    try writer.writeInt(u16, 0, .little);

    // File comment length
    try writer.writeInt(u16, 0, .little);

    // Disk number start
    try writer.writeInt(u16, 0, .little);

    // Internal file attributes
    try writer.writeInt(u16, 0, .little);

    // External file attributes (Unix regular file with 644 permissions)
    try writer.writeInt(u32, 0x81A40000, .little);

    // Relative offset of local header
    try writer.writeInt(u32, entry.local_header_offset, .little);

    // File name
    try writer.writeAll(entry.name);
}

/// Write the end of central directory record
fn write_end_record(
    writer: anytype,
    entry_count: u16,
    cd_size: u32,
    cd_offset: u32,
) !void
{
    // End of central directory signature
    try writer.writeAll(&zip.end_record_sig);

    // Number of this disk
    try writer.writeInt(u16, 0, .little);

    // Disk where central directory starts
    try writer.writeInt(u16, 0, .little);

    // Number of central directory records on this disk
    try writer.writeInt(u16, entry_count, .little);

    // Total number of central directory records
    try writer.writeInt(u16, entry_count, .little);

    // Size of central directory
    try writer.writeInt(u32, cd_size, .little);

    // Offset of start of central directory
    try writer.writeInt(u32, cd_offset, .little);

    // Comment length
    try writer.writeInt(u16, 0, .little);
}

// ----------------------------------------------------------------------------
// Tests
// ----------------------------------------------------------------------------

test "tlz_bundle: module compiles"
{
    _ = ZipEntry{
        .name = "test.txt",
        .data = "hello",
        .crc32 = 0,
        .local_header_offset = 0,
    };
}

test "tlz_bundle: CRC32 calculation"
{
    // Test CRC32 with known value
    const data = "hello world";
    const crc = calculate_crc32(data);

    // CRC32 of "hello world" should be 0x0D4A1185
    try std.testing.expectEqual(@as(u32, 0x0D4A1185), crc);
}

test "tlz_bundle: write and verify ZIP structure"
{
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    // A minimal timeline
    var timeline: schema.Timeline = .{ .name = "Test Timeline" };

    // Write to temp file
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [test_output.MAX_PATH_BYTES]u8 = undefined;
    const test_path = try test_output.tmp_file_path(
        &tmp,
        &path_buf,
        "test_tlz_write.tlz",
    );
    try write_to_file(allocator, io, .init(&timeline), test_path, .tlz, .{});

    // Verify file exists and has valid ZIP structure
    const file = try std.Io.Dir.cwd().openFile(io, test_path, .{});
    defer file.close(io);

    // Check first 4 bytes are ZIP local file header signature
    var sig: [4]u8 = undefined;
    const bytes_read = try file.readPositionalAll(io, &sig, 0);
    try std.testing.expectEqual(@as(usize, 4), bytes_read);
    try std.testing.expectEqualSlices(u8, &zip.local_file_header_sig, &sig);

    // Verify file size is reasonable (should have version.txt + content.tla)
    const stat = try file.stat(io);
    // Should be more than just headers
    try std.testing.expect(stat.size > 100);
}

/// The URI of the first clip with a URI data reference, if any.
fn first_clip_uri(
    handle: adapter.CompositionItemHandle,
) ?[]const u8
{
    const children: []const adapter.CompositionItemHandle = switch (handle) {
        .clip => |clip|
            return switch (clip.media.data_reference) {
                .uri => |uri| uri.target_uri,
                else => null,
            },
        .track => |track| track.children,
        .stack => |stack| stack.children,
        .timeline => |timeline| timeline.tracks.children,
        else => &.{},
    };
    for (children)
        |child|
    {
        if (first_clip_uri(child))
            |uri|
        {
            return uri;
        }
    }
    return null;
}

test "tlz_bundle: media bundling with app.png"
{
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    // Load the test timeline that references app.png
    var root = try adapter.read_from_file(
        allocator,
        io,
        "test_files/simple_cut_with_media.tla",
        .{},
    );
    defer root.deinit(allocator);

    const original_uri = try allocator.dupe(
        u8,
        first_clip_uri(root).?,
    );
    defer allocator.free(original_uri);

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [test_output.MAX_PATH_BYTES]u8 = undefined;
    const test_path = try test_output.tmp_file_path(
        &tmp,
        &path_buf,
        "test_media_bundle.tlz",
    );
    try write_to_file(
        allocator,
        io,
        root,
        test_path,
        .tlz,
        .{
            .maybe_bundle_options = .{
                .content_format = .tla,
                .media_policy = .missing_if_not_file,
                // Resolve relative paths from tla file location
                .maybe_media_base_dir = "test_files",
            },
        },
    );

    // The caller's data is unchanged by bundling.
    try std.testing.expectEqualStrings(
        original_uri,
        first_clip_uri(root).?,
    );

    // Verify ZIP structure
    const bundle_file = try std.Io.Dir.cwd().openFile(io, test_path, .{});
    defer bundle_file.close(io);

    var sig: [4]u8 = undefined;
    const bytes_read = try bundle_file.readPositionalAll(io, &sig, 0);
    try std.testing.expectEqual(@as(usize, 4), bytes_read);
    try std.testing.expectEqualSlices(u8, &zip.local_file_header_sig, &sig);

    const stat = try bundle_file.stat(io);
    try std.testing.expect(stat.size > 100);

    // Read the bundle back: the bundled URI points into media/.
    var bundled = try read_from_file(allocator, io, test_path, .tlz, .{});
    defer bundled.deinit(allocator);

    const bundled_uri = first_clip_uri(bundled).?;
    try std.testing.expect(
        std.mem.startsWith(u8, bundled_uri, utils.BUNDLE_DIR_NAME ++ "/"),
    );
    try std.testing.expectEqualStrings(
        utils.get_basename(original_uri),
        utils.get_basename(bundled_uri),
    );
}

test "tlz_bundle: version.txt values"
{
    try check_bundle_version(utils.BUNDLE_VERSION);
    try check_bundle_version("1.2.3\n");
    try check_bundle_version(" 1.0.10 \r\n");
    try check_bundle_version("\x0b1.0.0\x0c");
    try check_bundle_version("01.99999999999.0");
    const at_limit = "1.0.0" ++ @as([MAX_VERSION_BYTES - 5]u8, @splat(' '));
    try check_bundle_version(at_limit);

    for ([_][]const u8{ "2.0.0", "0.9.0", "10.0.0", "99999999999.0.0" })
        |text|
    {
        try std.testing.expectError(
            TlzError.UnsupportedVersion,
            check_bundle_version(text),
        );
    }

    const too_long = at_limit ++ " ";
    for (
        [_][]const u8{
            "",
            "abc",
            "1.0",
            "1.0.0.0",
            "1..0",
            "+1.0.0",
            "1_0.0.0",
            "1.0_0.0",
            "1.0.0-beta",
            "1.0.0\x00",
            "\xef\xbb\xbf1.0.0",
            too_long,
        },
    ) |text|
    {
        try std.testing.expectError(
            TlzError.InvalidVersion,
            check_bundle_version(text),
        );
    }
}

/// Test helper: write a bundle at `path` (see `test_archive_bytes`).
fn write_test_bundle(
    allocator: std.mem.Allocator,
    path: []const u8,
    maybe_version: ?[]const u8,
    maybe_content_name: ?[]const u8,
) !void
{
    const io = std.testing.io;
    const bytes = try test_archive_bytes(
        allocator,
        maybe_version,
        maybe_content_name,
        &.{},
    );
    defer allocator.free(bytes);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = bytes });
}

/// Test helper: the bytes (owned by the caller) of a bundle with
/// `maybe_version` as its version.txt, under `maybe_content_name` a small
/// timeline (or collection, for collection content names) named
/// "versioned", then the `extra` entries.
fn test_archive_bytes(
    allocator: std.mem.Allocator,
    maybe_version: ?[]const u8,
    maybe_content_name: ?[]const u8,
    extra: []const ZipEntry,
) ![]u8
{
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const arena_alloc = arena.allocator();

    var entries: std.ArrayList(ZipEntry) = .empty;
    if (maybe_version)
        |version|
    {
        try entries.append(
            arena_alloc,
            .{ .name = utils.BUNDLE_VERSION_FILE, .data = version },
        );
    }
    if (maybe_content_name)
        |content_name|
    {
        var timeline: schema.Timeline = .{ .name = "versioned" };
        var collection: schema.Collection = .{ .name = "versioned" };
        const content_format = content_entry_format(content_name).?;
        const handle: adapter.CompositionItemHandle = (
            if (adapter.descriptor(content_format).is_collection) .init(
                &collection,
            )
            else .init(&timeline)
        );
        var content: std.Io.Writer.Allocating = .init(arena_alloc);
        try adapter.write_handle(
            arena_alloc,
            handle,
            &content.writer,
            content_format,
            .{},
        );
        try entries.append(
            arena_alloc,
            .{ .name = content_name, .data = content.written() },
        );
    }
    try entries.appendSlice(arena_alloc, extra);

    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    try write_archive(&out.writer, entries.items);
    return try out.toOwnedSlice();
}

test "tlz_bundle: reading checks version.txt before anything else"
{
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [test_output.MAX_PATH_BYTES]u8 = undefined;
    const path = try test_output.tmp_file_path(&tmp, &path_buf, "v.zip");

    try tmp.dir.createDirPath(io, "extracted");
    var extract_buf: [test_output.MAX_PATH_BYTES]u8 = undefined;
    const extract_path = try test_output.tmp_file_path(
        &tmp,
        &extract_buf,
        "extracted",
    );
    const options: format_m.ReadOptions = .{
        .maybe_extract_to_directory = extract_path,
    };

    // a newer minor version is read, for timelines and collections
    {
        try write_test_bundle(
            allocator,
            path,
            "1.4.0\n",
            utils.BUNDLE_CONTENT_TLA,
        );
        var root = try read_from_file(allocator, io, path, .tlz, .{});
        defer root.deinit(allocator);
        try std.testing.expectEqualStrings("versioned", root.timeline.name);
    }
    {
        try write_test_bundle(
            allocator,
            path,
            "1.4.0\n",
            utils.BUNDLE_CONTENT_TLCA,
        );
        var root = try read_from_file(allocator, io, path, .tlcz, .{});
        defer root.deinit(allocator);
        try std.testing.expectEqualStrings(
            "versioned",
            root.collection.name,
        );
    }

    // content that fails to decode: nothing is extracted either
    {
        var entries = [_]ZipEntry{
            .{ .name = utils.BUNDLE_VERSION_FILE, .data = "1.0.0" },
            .{ .name = utils.BUNDLE_CONTENT_TLA, .data = ".{ .broken" },
        };
        const file = try std.Io.Dir.cwd().createFile(io, path, .{});
        defer file.close(io);
        var buf: [4096]u8 = undefined;
        var buffered = file.writer(io, &buf);
        try write_archive(&buffered.interface, &entries);
        try buffered.end();
    }
    if (read_from_file(allocator, io, path, .tlz, options) catch null)
        |root|
    {
        var unexpected = root;
        unexpected.deinit(allocator);
        return error.TestExpectedError;
    }
    try std.testing.expectError(
        error.FileNotFound,
        tmp.dir.access(io, "extracted/" ++ utils.BUNDLE_VERSION_FILE, .{}),
    );

    const Case = struct {
        ?[]const u8,
        ?[]const u8,
        format_m.FileFormat,
        TlzError,
    };
    const TLA = utils.BUNDLE_CONTENT_TLA;
    const TLCA = utils.BUNDLE_CONTENT_TLCA;
    const OVERSIZED = "1.0.0" ++ @as([MAX_VERSION_BYTES - 4]u8, @splat(' '));
    for (
        [_]Case{
            .{ "2.0.0", TLA, .tlz, TlzError.UnsupportedVersion },
            .{ "2.0.0", TLA, .tlcz, TlzError.UnsupportedVersion },
            .{ "2.0.0", TLCA, .tlcz, TlzError.UnsupportedVersion },
            .{ "garbage", TLA, .tlz, TlzError.InvalidVersion },
            .{ "", TLA, .tlz, TlzError.InvalidVersion },
            .{ null, TLA, .tlz, TlzError.InvalidVersion },
            .{ null, TLCA, .tlcz, TlzError.InvalidVersion },
            .{ OVERSIZED, TLA, .tlz, TlzError.InvalidVersion },
            // the version is checked before the content
            .{ "1.0.0", null, .tlz, TlzError.NoContentFile },
            .{ "1.0.0", TLCA, .tlz, TlzError.NoContentFile },
        },
    ) |case|
    {
        try write_test_bundle(allocator, path, case[0], case[1]);
        try std.testing.expectError(
            case[3],
            read_from_file(allocator, io, path, case[2], options),
        );
        // nothing was extracted
        for ([_][]const u8{ utils.BUNDLE_VERSION_FILE, TLA, TLCA })
            |name|
        {
            var name_buf: [64]u8 = undefined;
            try std.testing.expectError(
                error.FileNotFound,
                tmp.dir.access(
                    io,
                    try std.fmt.bufPrint(&name_buf, "extracted/{s}", .{name}),
                    .{},
                ),
            );
        }
    }
}

/// Test helper: the error reading the bundle at `path` fails with, or
/// `error.TestExpectedError` if it is read.
fn expect_read_failure(
    path: []const u8,
    options: format_m.ReadOptions,
) anyerror
{
    const allocator = std.testing.allocator;
    if (read_from_file(allocator, std.testing.io, path, .tlz, options))
        |root|
    {
        var unexpected = root;
        unexpected.deinit(allocator);
        return error.TestExpectedError;
    }
    else |err|
    {
        return err;
    }
}

test "tlz_bundle: unsafe entry names are rejected before extracting"
{
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [test_output.MAX_PATH_BYTES]u8 = undefined;
    const path = try test_output.tmp_file_path(&tmp, &path_buf, "u.tlz");
    try tmp.dir.createDirPath(io, "extracted/inner");
    var extract_buf: [test_output.MAX_PATH_BYTES]u8 = undefined;
    const extract_path = try test_output.tmp_file_path(
        &tmp,
        &extract_buf,
        "extracted/inner",
    );

    for (
        [_][]const u8{
            "../escaped.txt",
            "media/../../escaped.txt",
            "/tmp/wrinkles_bundle_escaped.txt",
            "media\\escaped.txt",
            "",
        },
    ) |name|
    {
        const bytes = try test_archive_bytes(
            allocator,
            utils.BUNDLE_VERSION,
            utils.BUNDLE_CONTENT_TLA,
            &.{.{ .name = name, .data = "escaped" }},
        );
        defer allocator.free(bytes);
        try std.Io.Dir.cwd().writeFile(
            io,
            .{ .sub_path = path, .data = bytes },
        );

        try std.testing.expectEqual(
            TlzError.InvalidTlzArchive,
            expect_read_failure(
                path,
                .{ .maybe_extract_to_directory = extract_path },
            ),
        );
        // nothing was written, inside or outside the directory
        try std.testing.expectError(
            error.FileNotFound,
            tmp.dir.access(io, "extracted/inner/version.txt", .{}),
        );
        try std.testing.expectError(
            error.FileNotFound,
            tmp.dir.access(io, "extracted/escaped.txt", .{}),
        );
        try std.testing.expectError(
            error.FileNotFound,
            std.Io.Dir.cwd().access(
                io,
                "/tmp/wrinkles_bundle_escaped.txt",
                .{},
            ),
        );
    }
}

/// Test helper: every prefix of the archive `bytes` (losing the end
/// record), and `bytes` with 1..n bytes before its end record removed (so
/// the offsets and sizes the end record and central directory hold are
/// wrong), written to `path` and read with extraction to `extract_path`:
/// each is `error.InvalidTlzArchive` and extracts nothing.
fn expect_damaged_archives_invalid(
    tmp: *std.testing.TmpDir,
    path: []const u8,
    extract_path: []const u8,
    bytes: []const u8,
) !void
{
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    const options: format_m.ReadOptions = .{
        .maybe_extract_to_directory = extract_path,
    };

    const end_record_len = @sizeOf(zip.EndRecord);
    const end_record = bytes[bytes.len - end_record_len..];
    var damaged: std.ArrayList(u8) = .empty;
    defer damaged.deinit(allocator);

    for (0..2 * bytes.len - end_record_len)
        |i|
    {
        damaged.clearRetainingCapacity();
        if (i < bytes.len)
        {
            try damaged.appendSlice(allocator, bytes[0..i]);
        }
        else
        {
            const cut = i - bytes.len + 1;
            try damaged.appendSlice(
                allocator,
                bytes[0..bytes.len - end_record_len - cut],
            );
            try damaged.appendSlice(allocator, end_record);
        }
        try std.Io.Dir.cwd().writeFile(
            io,
            .{ .sub_path = path, .data = damaged.items },
        );
        try std.testing.expectEqual(
            TlzError.InvalidTlzArchive,
            expect_read_failure(path, options),
        );
        try std.testing.expectError(
            error.FileNotFound,
            tmp.dir.access(io, "extracted/version.txt", .{}),
        );
    }
}

test "tlz_bundle: truncated and corrupt archives are InvalidTlzArchive"
{
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [test_output.MAX_PATH_BYTES]u8 = undefined;
    const path = try test_output.tmp_file_path(&tmp, &path_buf, "t.tlz");
    try tmp.dir.createDirPath(io, "extracted");
    var extract_buf: [test_output.MAX_PATH_BYTES]u8 = undefined;
    const extract_path = try test_output.tmp_file_path(
        &tmp,
        &extract_buf,
        "extracted",
    );

    const bytes = try test_archive_bytes(
        allocator,
        utils.BUNDLE_VERSION,
        utils.BUNDLE_CONTENT_TLA,
        &.{.{ .name = "media/a.txt", .data = "media" }},
    );
    defer allocator.free(bytes);
    try expect_damaged_archives_invalid(&tmp, path, extract_path, bytes);
}

test "tlz_bundle: extraction does not overwrite existing files"
{
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [test_output.MAX_PATH_BYTES]u8 = undefined;
    const path = try test_output.tmp_file_path(&tmp, &path_buf, "o.tlz");
    try write_test_bundle(
        allocator,
        path,
        utils.BUNDLE_VERSION,
        utils.BUNDLE_CONTENT_TLA,
    );

    try tmp.dir.createDirPath(io, "extracted");
    try tmp.dir.writeFile(
        io,
        .{ .sub_path = "extracted/version.txt", .data = "mine" },
    );
    var extract_buf: [test_output.MAX_PATH_BYTES]u8 = undefined;
    const extract_path = try test_output.tmp_file_path(
        &tmp,
        &extract_buf,
        "extracted",
    );

    // the read result is freed (std.testing.allocator checks)
    try std.testing.expectEqual(
        error.PathAlreadyExists,
        expect_read_failure(
            path,
            .{ .maybe_extract_to_directory = extract_path },
        ),
    );
    var buf: [16]u8 = undefined;
    try std.testing.expectEqualStrings(
        "mine",
        try tmp.dir.readFile(io, "extracted/version.txt", &buf),
    );
}

/// Builds the hostile and malformed archives these tests need.
const RawZip = zip_builder.ZipBuilder;

/// Test helper: write `bytes` to `path` and check every entry of it with
/// an `EntryChecker`; returns the number of entries that passed, or the
/// error the first failing one raised.
fn checked_entries(
    path: []const u8,
    bytes: []const u8,
    check_collisions: bool,
) !usize
{
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = bytes });

    const file = try std.Io.Dir.cwd().openFile(io, path, .{});
    defer file.close(io);
    var reader_buf: [4096]u8 = undefined;
    var file_reader = file.reader(io, &reader_buf);
    var checker: EntryChecker = try .init(
        allocator,
        &file_reader,
        check_collisions,
    );
    defer checker.deinit();

    var name_buf: [std.fs.max_path_bytes]u8 = undefined;
    var count: usize = 0;
    while (try checker.next())
        |entry|
    {
        const name = (
            entry.getFilename(
                &file_reader,
                &name_buf,
                .{},
            )
            catch |err| return archive_error(&file_reader, err)
        );
        try checker.check(entry, name);
        count += 1;
    }
    return count;
}

test "tlz_bundle: hostile headers are InvalidTlzArchive, not a crash"
{
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [test_output.MAX_PATH_BYTES]u8 = undefined;
    const path = try test_output.tmp_file_path(&tmp, &path_buf, "h.tlz");

    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();

    // a central directory header whose lengths overflow the u16 sum in
    // `std.zip.Iterator.next`
    try out.writer.writeStruct(
        zip.CentralDirectoryFileHeader{
            .signature = zip.central_file_header_sig,
            .version_made_by = 20,
            .version_needed_to_extract = 20,
            .flags = @bitCast(@as(u16, 0)),
            .compression_method = .store,
            .last_modification_time = 0,
            .last_modification_date = 0,
            .crc32 = 0,
            .compressed_size = 0,
            .uncompressed_size = 0,
            .filename_len = 0xFFFF,
            .extra_len = 0xFFFF,
            .comment_len = 0xFFFF,
            .disk_number = 0,
            .internal_file_attributes = 0,
            .external_file_attributes = 0,
            .local_file_header_offset = 0,
        },
        .little,
    );
    try out.writer.writeStruct(
        zip.EndRecord{
            .signature = zip.end_record_sig,
            .disk_number = 0,
            .central_directory_disk_number = 0,
            .record_count_disk = 1,
            .record_count_total = 1,
            .central_directory_size = @sizeOf(zip.CentralDirectoryFileHeader),
            .central_directory_offset = 0,
            .comment_len = 0,
        },
        .little,
    );
    try std.Io.Dir.cwd().writeFile(
        io,
        .{ .sub_path = path, .data = out.written() },
    );
    try std.testing.expectEqual(
        TlzError.InvalidTlzArchive,
        expect_read_failure(path, .{}),
    );

    // a zip64 end record whose central directory offset + size overflow
    out.clearRetainingCapacity();
    try out.writer.writeStruct(
        zip.EndRecord64{
            .signature = zip.end_record64_sig,
            .end_record_size = @sizeOf(zip.EndRecord64) - 12,
            .version_made_by = 45,
            .version_needed_to_extract = 45,
            .disk_number = 0,
            .central_directory_disk_number = 0,
            .record_count_disk = 1,
            .record_count_total = 1,
            .central_directory_size = 0x200,
            .central_directory_offset = 0xFFFF_FFFF_FFFF_FF00,
        },
        .little,
    );
    try out.writer.writeStruct(
        zip.EndLocator64{
            .signature = zip.end_locator64_sig,
            .zip64_disk_count = 0,
            .record_file_offset = 0,
            .total_disk_count = 1,
        },
        .little,
    );
    try out.writer.writeStruct(
        zip.EndRecord{
            .signature = zip.end_record_sig,
            .disk_number = 0,
            .central_directory_disk_number = 0,
            .record_count_disk = 1,
            .record_count_total = 1,
            .central_directory_size = 0x200,
            .central_directory_offset = 0xFFFF_FFFF,
            .comment_len = 0,
        },
        .little,
    );
    try std.Io.Dir.cwd().writeFile(
        io,
        .{ .sub_path = path, .data = out.written() },
    );
    try std.testing.expectEqual(
        TlzError.InvalidTlzArchive,
        expect_read_failure(path, .{}),
    );
}

test "tlz_bundle: declared sizes are limited"
{
    const allocator = std.testing.allocator;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [test_output.MAX_PATH_BYTES]u8 = undefined;
    const path = try test_output.tmp_file_path(&tmp, &path_buf, "s.tlz");

    const data: [1000]u8 = @splat('x');

    const Case = struct { RawZip.Entry, ?TlzError };
    for (
        [_]Case{
            .{ .{ .name = "a", .data = &data }, null },
            // a stored entry is exactly its data
            .{
                .{
                    .name = "a",
                    .data = &data,
                    .maybe_uncompressed_size = 1001,
                },
                TlzError.InvalidTlzArchive,
            },
            .{
                .{
                    .name = "a",
                    .data = &data,
                    .maybe_uncompressed_size = 999,
                },
                TlzError.InvalidTlzArchive,
            },
            // compressed entries are not supported, however small
            .{
                .{ .name = "a", .data = &data, .method = .deflate },
                TlzError.InvalidTlzArchive,
            },
            .{
                .{ .name = "a", .data = &data, .method = @enumFromInt(12) },
                TlzError.InvalidTlzArchive,
            },
            .{
                .{ .name = "a", .data = &data, .encrypted = true },
                TlzError.InvalidTlzArchive,
            },
        },
    ) |case|
    {
        var raw: RawZip = .init(allocator);
        defer raw.deinit();
        _ = try raw.add(case[0]);
        const bytes = try raw.finish(allocator);
        defer allocator.free(bytes);
        if (case[1])
            |expected|
        {
            try std.testing.expectError(
                expected,
                checked_entries(path, bytes, false),
            );
        }
        else
        {
            try std.testing.expectEqual(
                1,
                checked_entries(path, bytes, false),
            );
        }
    }

    // entries sharing one entry's data: each is its data's size, but
    // together they declare more than the file holds
    const shared_data: [1000]u8 = @splat('x');
    for ([_]usize{ 1, 2, 3, 50 })
        |count|
    {
        var raw: RawZip = .init(allocator);
        defer raw.deinit();
        const shared = try raw.add(.{ .name = "m000", .data = &shared_data });
        for (1..count)
            |i|
        {
            var name_buf: [4]u8 = undefined;
            _ = try raw.add(
                .{
                    .name = try std.fmt.bufPrint(&name_buf, "m{d:0>3}", .{i}),
                    .data = &shared_data,
                    .maybe_shared_offset = shared,
                },
            );
        }
        const bytes = try raw.finish(allocator);
        defer allocator.free(bytes);
        if (count == 1)
        {
            try std.testing.expectEqual(
                1,
                checked_entries(path, bytes, false),
            );
        }
        else
        {
            try std.testing.expectError(
                TlzError.InvalidTlzArchive,
                checked_entries(path, bytes, false),
            );
        }
    }

    // distinct entries filling the file are fine
    {
        var raw: RawZip = .init(allocator);
        defer raw.deinit();
        for (0..50)
            |i|
        {
            var name_buf: [4]u8 = undefined;
            _ = try raw.add(
                .{
                    .name = try std.fmt.bufPrint(&name_buf, "m{d:0>3}", .{i}),
                    .data = &shared_data,
                },
            );
        }
        const bytes = try raw.finish(allocator);
        defer allocator.free(bytes);
        try std.testing.expectEqual(50, checked_entries(path, bytes, false));
    }
}

test "tlz_bundle: a compressed entry fails the read"
{
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [test_output.MAX_PATH_BYTES]u8 = undefined;
    const path = try test_output.tmp_file_path(&tmp, &path_buf, "c.tlz");
    try tmp.dir.createDirPath(io, "extracted");
    var extract_buf: [test_output.MAX_PATH_BYTES]u8 = undefined;
    const extract_path = try test_output.tmp_file_path(
        &tmp,
        &extract_buf,
        "extracted",
    );

    // the content, the version and a media entry in turn
    for ([_]usize{ 0, 1, 2 })
        |compressed|
    {
        var raw: RawZip = .init(allocator);
        defer raw.deinit();
        _ = try raw.add(
            .{
                .name = utils.BUNDLE_VERSION_FILE,
                .data = utils.BUNDLE_VERSION,
                .method = if (compressed == 0) .deflate else .store,
            },
        );
        _ = try raw.add(
            .{
                .name = utils.BUNDLE_CONTENT_TLA,
                .data = ".{ .name = \"x\" }",
                .method = if (compressed == 1) .deflate else .store,
            },
        );
        _ = try raw.add(
            .{
                .name = "media/a.txt",
                .data = "media",
                .method = if (compressed == 2) .deflate else .store,
            },
        );
        const bytes = try raw.finish(allocator);
        defer allocator.free(bytes);
        try std.Io.Dir.cwd().writeFile(
            io,
            .{ .sub_path = path, .data = bytes },
        );

        const read_options = [_]format_m.ReadOptions{
            .{},
            .{ .maybe_extract_to_directory = extract_path },
        };
        for (read_options)
            |options|
        {
            try std.testing.expectEqual(
                TlzError.InvalidTlzArchive,
                expect_read_failure(path, options),
            );
        }
        try std.testing.expectError(
            error.FileNotFound,
            tmp.dir.access(io, "extracted/version.txt", .{}),
        );
    }
}

test "tlz_bundle: names that would fail extraction are rejected first"
{
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [test_output.MAX_PATH_BYTES]u8 = undefined;
    const path = try test_output.tmp_file_path(&tmp, &path_buf, "n.tlz");
    try tmp.dir.createDirPath(io, "extracted");
    var extract_buf: [test_output.MAX_PATH_BYTES]u8 = undefined;
    const extract_path = try test_output.tmp_file_path(
        &tmp,
        &extract_buf,
        "extracted",
    );

    const long_name: [std.fs.max_path_bytes]u8 = @splat('n');
    const long_component = (
        "media/"
        ++ @as(
            [std.fs.max_name_bytes + 1]u8,
            @splat('c'),
        )
    );
    const Names = []const []const u8;
    for (
        [_]Names{
            &.{"media/a\x00b"},
            &.{&long_name},
            &.{long_component},
            &.{"media//a"},
            &.{"./media/a"},
            &.{"media/./a"},
            &.{ "media/a", "media/a" },
            &.{ "media/A", "media/a" },
            &.{ "media/a", "media/a/b" },
            &.{ "media/a/b", "media/a" },
            &.{ "media/a", "media/a/" },
        },
    ) |names|
    {
        var extra: [2]ZipEntry = undefined;
        for (names, 0..)
            |name, i|
        {
            extra[i] = .{ .name = name, .data = "" };
        }
        const bytes = try test_archive_bytes(
            allocator,
            utils.BUNDLE_VERSION,
            utils.BUNDLE_CONTENT_TLA,
            extra[0..names.len],
        );
        defer allocator.free(bytes);
        try std.Io.Dir.cwd().writeFile(
            io,
            .{ .sub_path = path, .data = bytes },
        );
        try std.testing.expectEqual(
            TlzError.InvalidTlzArchive,
            expect_read_failure(
                path,
                .{ .maybe_extract_to_directory = extract_path },
            ),
        );
        try std.testing.expectError(
            error.FileNotFound,
            tmp.dir.access(io, "extracted/version.txt", .{}),
        );
    }

    // collisions only matter when extracting
    {
        const bytes = try test_archive_bytes(
            allocator,
            utils.BUNDLE_VERSION,
            utils.BUNDLE_CONTENT_TLA,
            &.{
                .{ .name = "media/a", .data = "" },
                .{ .name = "media/a", .data = "" },
            },
        );
        defer allocator.free(bytes);
        try std.Io.Dir.cwd().writeFile(
            io,
            .{ .sub_path = path, .data = bytes },
        );
        var root = try read_from_file(allocator, io, path, .tlz, .{});
        root.deinit(allocator);
    }

    // directory entries are fine, and are extracted
    {
        const bytes = try test_archive_bytes(
            allocator,
            utils.BUNDLE_VERSION,
            utils.BUNDLE_CONTENT_TLA,
            &.{
                .{ .name = "media/", .data = "" },
                .{ .name = "media/empty/", .data = "" },
                .{ .name = "media/a.txt", .data = "a" },
                .{ .name = "media/", .data = "" },
            },
        );
        defer allocator.free(bytes);
        try std.Io.Dir.cwd().writeFile(
            io,
            .{ .sub_path = path, .data = bytes },
        );
        var root = try read_from_file(
            allocator,
            io,
            path,
            .tlz,
            .{ .maybe_extract_to_directory = extract_path },
        );
        root.deinit(allocator);
        var dir = try tmp.dir.openDir(io, "extracted/media/empty", .{});
        dir.close(io);
        try tmp.dir.access(io, "extracted/media/a.txt", .{});
    }
}
