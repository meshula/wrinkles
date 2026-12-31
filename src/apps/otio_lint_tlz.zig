//! Check whether TLZ/TLCZ bundles are valid: the reference for what a
//! conforming bundle is (see `docs/tlz_bundle_format.md`).

const std = @import("std");

const otio = @import("opentimelineio");

const serialization = otio.serialization;
const bundle_lint = serialization.bundle_lint;

/// Parsed command line arguments
const ParsedArgs = struct {
    files: []const []const u8,
    json: bool = false,
    quiet: bool = false,
    list_codes: bool = false,
};

const USAGE =
    \\
    \\Check whether TLZ/TLCZ bundles (.tlz, .tlcz) are valid.
    \\
    \\A conforming bundle is exactly what the wrinkles writer produces:
    \\stored entries in the order version.txt, content, media/<name>, with
    \\correct CRCs and no extra fields or comments.  Every violation found
    \\is reported with a stable code; the library reader's verdict (which
    \\is more lenient) is reported as well.  See docs/tlz_bundle_format.md.
    \\
    \\usage:
    \\  otio-lint-tlz [options] file.tlz [file.tlcz ...]
    \\
    \\Options:
    \\  -h, --help        Print this message and exit
    \\  --json            Print the report as JSON (an array, one object per
    \\                    file) instead of text
    \\  -q, --quiet       Print nothing; the exit code is the result
    \\  --list-codes      Print every code with its description and exit
    \\  --               The rest are file names (even if they start with -)
    \\
    \\Exit code: 0 if every file conforms, 1 if one does not, 2 for a usage
    \\error or a file that cannot be read.
    \\
    \\
;

/// Print the usage and `msg`, and exit with `code`.
fn usage(
    msg: []const u8,
    code: u8,
) noreturn
{
    std.debug.print(USAGE ++ "{s}\n", .{msg});
    std.process.exit(code);
}

fn parse_args(
    allocator: std.mem.Allocator,
    args: std.process.Args,
) !ParsedArgs
{
    var arg_iter = args.iterate();
    // the app name
    _ = arg_iter.skip();

    var files: std.ArrayList([]const u8) = .empty;
    errdefer files.deinit(allocator);
    var parsed: ParsedArgs = .{ .files = &.{} };
    var only_files = false;

    while (arg_iter.next())
        |arg|
    {
        if (only_files)
        {
            try files.append(allocator, arg);
        }
        else if (std.mem.eql(u8, arg, "--"))
        {
            only_files = true;
        }
        else if (
            std.mem.eql(u8, arg, "-h")
            or std.mem.eql(u8, arg, "--help")
        )
        {
            usage("", 0);
        }
        else if (std.mem.eql(u8, arg, "--json"))
        {
            parsed.json = true;
        }
        else if (
            std.mem.eql(u8, arg, "-q")
            or std.mem.eql(u8, arg, "--quiet")
        )
        {
            parsed.quiet = true;
        }
        else if (std.mem.eql(u8, arg, "--list-codes"))
        {
            parsed.list_codes = true;
        }
        else if (std.mem.startsWith(u8, arg, "-"))
        {
            usage("Error: unknown option.", 2);
        }
        else
        {
            try files.append(allocator, arg);
        }
    }
    parsed.files = try files.toOwnedSlice(allocator);
    return parsed;
}

/// A problem, as JSON (the strings are valid UTF-8; see `printable`).
const JsonProblem = struct {
    code: []const u8,
    entry: []const u8,
    detail: []const u8,
};

/// The library reader's verdict, as JSON.
const JsonReader = struct {
    accepts: bool,
    maybe_error: ?[]const u8,
    line: usize,
    column: usize,
};

/// The result for one file, as JSON.  A file that could not be read has
/// `maybe_read_error`, no problems and no maybe_reader verdict.
const JsonFile = struct {
    file: []const u8,
    conforming: bool,
    maybe_read_error: ?[]const u8 = null,
    problems: []const JsonProblem = &.{},
    maybe_reader: ?JsonReader = null,
};

/// `bytes` with what could confuse a terminal or a consumer made visible:
/// control characters and bytes that are not valid UTF-8 are written as
/// `\xNN`.  (Entry names come from the file and can hold anything.)
fn printable(
    allocator: std.mem.Allocator,
    bytes: []const u8,
) ![]u8
{
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    var index: usize = 0;
    while (index < bytes.len)
    {
        const byte = bytes[index];
        const sequence_len = (
            if (byte < 0x80) 1
            else std.unicode.utf8ByteSequenceLength(byte) catch 0
        );
        const valid = (
            sequence_len > 0
            and (index + sequence_len <= bytes.len)
            and std.unicode.utf8ValidateSlice(
                bytes[index..][0..sequence_len],
            )
        );
        if (
            !valid
            or byte < 0x20
            or byte == 0x7f
        )
        {
            try out.writer.print("\\x{x:0>2}", .{byte});
            index += 1;
        }
        else
        {
            try out.writer.writeAll(bytes[index..][0..sequence_len]);
            index += sequence_len;
        }
    }
    return try out.toOwnedSlice();
}

/// The bundle format of `filepath`, from its extension, or null if it is
/// not a bundle.
fn bundle_format_of(
    filepath: []const u8,
) ?serialization.FileFormat
{
    const format = (
        serialization.FileFormat.from_path(filepath)
        catch {
            return null;
        }
    );
    return switch (format) {
        .tlz, .tlcz => format,
        else => null,
    };
}

/// What happened for one file, for the exit code.
const Outcome = enum { conforming, not_conforming, unreadable };

/// The JSON for `report`: everything is copied into `scratch`, so the
/// result outlives the report.
fn json_file(
    scratch: std.mem.Allocator,
    shown_path: []const u8,
    report: bundle_lint.Report,
) !JsonFile
{
    const problems = try scratch.alloc(JsonProblem, report.problems.len);
    for (report.problems, problems)
        |problem, *json_problem|
    {
        json_problem.* = .{
            .code = @tagName(problem.code),
            .entry = try printable(scratch, problem.entry),
            .detail = try printable(scratch, problem.detail),
        };
    }
    return .{
        .file = shown_path,
        .conforming = report.is_conforming(),
        .problems = problems,
        .maybe_reader = .{
            .accepts = report.reader.maybe_error_name == null,
            .maybe_error = if (report.reader.maybe_error_name)
                |name|
                try scratch.dupe(u8, name)
            else
                null,
            .line = report.reader.line,
            .column = report.reader.column,
        },
    };
}

fn write_text(
    allocator: std.mem.Allocator,
    out: *std.Io.Writer,
    filepath: []const u8,
    report: bundle_lint.Report,
) !void
{
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const scratch = arena.allocator();
    const shown_path = try printable(scratch, filepath);
    if (report.is_conforming())
    {
        try out.print("{s}: conforming\n", .{shown_path});
        return;
    }
    try out.print(
        "{s}: not conforming ({d} problem(s)",
        .{ shown_path, report.problems.len },
    );
    try out.writeAll(
        if (report.reader.maybe_error_name != null) ", reader rejects it)\n"
        else ")\n",
    );
    for (report.problems)
        |problem|
    {
        try out.print("  {t}", .{problem.code});
        if (problem.entry.len > 0)
        {
            try out.print("  {s}", .{try printable(scratch, problem.entry)});
        }
        if (problem.detail.len > 0)
        {
            try out.print(
                "  ({s})",
                .{try printable(scratch, problem.detail)},
            );
        }
        try out.print("\n      {s}\n", .{problem.code.description()});
    }
    if (report.reader.maybe_error_name)
        |name|
    {
        try out.print("  maybe_reader: {s}", .{name});
        if (report.reader.line > 0)
        {
            try out.print(
                " at line {d}, column {d}",
                .{ report.reader.line, report.reader.column },
            );
        }
        try out.writeAll("\n");
    }
}

pub fn main(
    init: std.process.Init,
) !void
{
    const allocator = init.gpa;
    const io = init.io;

    const args = try parse_args(allocator, init.minimal.args);
    defer allocator.free(args.files);

    var stdout_buffer: [16 * 1024]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(io, &stdout_buffer);
    const out = &stdout_writer.interface;
    defer out.flush() catch {};

    if (args.list_codes)
    {
        inline for (@typeInfo(bundle_lint.Code).@"enum".field_names)
            |name|
        {
            try out.print(
                "{s}\n    {s}\n",
                .{ name, @field(bundle_lint.Code, name).description() },
            );
        }
        return;
    }
    if (args.files.len == 0)
    {
        usage("Error: no input files.", 2);
    }

    // the JSON results and the escaped strings in them
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const scratch = arena.allocator();
    var results: std.ArrayList(JsonFile) = .empty;

    var worst: u8 = 0;
    for (args.files)
        |filepath|
    {
        const shown_path = try printable(scratch, filepath);
        const bundle_format = (
            bundle_format_of(filepath)
            orelse {
                std.log.err(
                    "{s}: not a bundle (expected a .tlz or .tlcz file)",
                    .{shown_path},
                );
                worst = 2;
                try results.append(
                    scratch,
                    .{
                        .file = shown_path,
                        .conforming = false,
                        .maybe_read_error = "not a bundle (expected .tlz or .tlcz)",
                    },
                );
                continue;
            }
        );
        var report = (
            bundle_lint.lint_file(
                allocator,
                io,
                filepath,
                bundle_format,
            )
            catch |err| {
                std.log.err("{s}: cannot read: {t}", .{ shown_path, err });
                worst = 2;
                try results.append(
                    scratch,
                    .{
                        .file = shown_path,
                        .conforming = false,
                        .maybe_read_error = @errorName(err),
                    },
                );
                continue;
            }
        );
        defer report.deinit();
        if (
            !report.is_conforming()
            and worst < 1
        )
        {
            worst = 1;
        }

        if (args.quiet)
        {
            continue;
        }
        if (args.json)
        {
            try results.append(
                scratch,
                try json_file(scratch, shown_path, report),
            );
        }
        else
        {
            try write_text(allocator, out, filepath, report);
        }
    }

    if (
        args.json
        and !args.quiet
    )
    {
        try std.json.Stringify.value(
            results.items,
            .{ .whitespace = .indent_2 },
            out,
        );
        try out.writeAll("\n");
    }
    try out.flush();
    if (worst != 0)
    {
        std.process.exit(worst);
    }
}

test "otio_lint_tlz: only .tlz and .tlcz are bundles"
{
    try std.testing.expectEqual(
        serialization.FileFormat.tlz,
        bundle_format_of("a/b.tlz").?,
    );
    try std.testing.expectEqual(
        serialization.FileFormat.tlcz,
        bundle_format_of("b.TLCZ").?,
    );
    try std.testing.expectEqual(null, bundle_format_of("b.tla"));
    try std.testing.expectEqual(null, bundle_format_of("b"));
    try std.testing.expectEqual(null, bundle_format_of("b.otio"));
}

test "otio_lint_tlz: printable escapes what could confuse a maybe_reader"
{
    const allocator = std.testing.allocator;

    const Case = struct { []const u8, []const u8 };
    for (
        [_]Case{
            .{ "plain/text.png", "plain/text.png" },
            .{
                "caf\xc3\xa9 \xf0\x9f\x98\x80",
                "caf\xc3\xa9 \xf0\x9f\x98\x80",
            },
            .{ "a\nb", "a\\x0ab" },
            .{ "x: conforming\n", "x: conforming\\x0a" },
            .{ "\x1b[31mred", "\\x1b[31mred" },
            .{ "del\x7f", "del\\x7f" },
            .{ "bad \xff\xfe", "bad \\xff\\xfe" },
            .{ "cut \xe2\x80", "cut \\xe2\\x80" },
            .{ "", "" },
        },
    ) |case|
    {
        const shown = try printable(allocator, case[0]);
        defer allocator.free(shown);
        try std.testing.expectEqualStrings(case[1], shown);
        // always valid UTF-8 (so valid in JSON)
        try std.testing.expect(std.unicode.utf8ValidateSlice(shown));
    }
}

test "otio_lint_tlz: the JSON does not point into the report"
{
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();

    const json = blk: {
        var report = try bundle_lint.lint_file(
            allocator,
            io,
            (
                "test_files/tlz_conformance/reader_rejects_other_major_versio"
                ++ "n.tlz"
            ),
            .tlz,
        );
        // freed before the JSON is used, as in `main`
        defer report.deinit();
        break :blk try json_file(arena.allocator(), "x.tlz", report);
    };
    try std.testing.expect(!json.conforming);
    try std.testing.expectEqualStrings(
        "UnsupportedVersion",
        json.maybe_reader.?.maybe_error.?,
    );

    var report = try bundle_lint.lint_file(
        allocator,
        io,
        "test_files/tlz_conformance/crc_mismatch.tlz",
        .tlz,
    );
    const crc_json = try json_file(arena.allocator(), "x.tlz", report);
    report.deinit();
    try std.testing.expectEqual(1, crc_json.problems.len);
    try std.testing.expectEqualStrings(
        "crc_mismatch",
        crc_json.problems[0].code,
    );
    try std.testing.expectEqualStrings(
        "media/a.png",
        crc_json.problems[0].entry,
    );
}
