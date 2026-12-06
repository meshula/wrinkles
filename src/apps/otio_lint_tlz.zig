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

    while (arg_iter.next())
        |arg|
    {
        if (std.mem.eql(u8, arg, "-h") or std.mem.eql(u8, arg, "--help"))
        {
            usage("", 0);
        }
        else if (std.mem.eql(u8, arg, "--json"))
        {
            parsed.json = true;
        }
        else if (std.mem.eql(u8, arg, "-q") or std.mem.eql(u8, arg, "--quiet"))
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

/// The result for one file, as JSON.
const JsonFile = struct {
    file: []const u8,
    conforming: bool,
    problems: []const bundle_lint.Problem,
    reader: struct {
        accepts: bool,
        @"error": ?[]const u8,
        line: usize,
        column: usize,
    },
};

/// The bundle format of `filepath`, from its extension, or null if it is
/// not a bundle.
fn bundle_format_of(
    filepath: []const u8,
) ?serialization.FileFormat
{
    const format = serialization.FileFormat.from_path(filepath) catch {
        return null;
    };
    return switch (format) {
        .tlz, .tlcz => format,
        else => null,
    };
}

/// What happened for one file, for the exit code.
const Outcome = enum { conforming, not_conforming, unreadable };

fn write_text(
    out: *std.Io.Writer,
    filepath: []const u8,
    report: bundle_lint.Report,
) !void
{
    if (report.is_conforming())
    {
        try out.print("{s}: conforming\n", .{filepath});
        return;
    }
    try out.print(
        "{s}: not conforming ({d} problem(s)",
        .{ filepath, report.problems.len },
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
            try out.print("  {s}", .{problem.entry});
        }
        if (problem.detail.len > 0)
        {
            try out.print("  ({s})", .{problem.detail});
        }
        try out.print("\n      {s}\n", .{problem.code.description()});
    }
    if (report.reader.maybe_error_name)
        |name|
    {
        try out.print("  reader: {s}", .{name});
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

    var results: std.ArrayList(JsonFile) = .empty;
    defer results.deinit(allocator);
    var reports: std.ArrayList(bundle_lint.Report) = .empty;
    defer {
        for (reports.items)
            |*report|
        {
            report.deinit();
        }
        reports.deinit(allocator);
    }

    var worst: u8 = 0;
    for (args.files)
        |filepath|
    {
        const bundle_format = bundle_format_of(filepath) orelse {
            std.log.err(
                "{s}: not a bundle (expected a .tlz or .tlcz file)",
                .{filepath},
            );
            worst = 2;
            continue;
        };
        var report = bundle_lint.lint_file(
            allocator,
            io,
            filepath,
            bundle_format,
        )
        catch |err| {
            std.log.err("{s}: cannot read: {t}", .{ filepath, err });
            worst = 2;
            continue;
        };
        if (!report.is_conforming() and worst < 1)
        {
            worst = 1;
        }

        if (args.json)
        {
            try reports.append(allocator, report);
            try results.append(
                allocator,
                .{
                    .file = filepath,
                    .conforming = report.is_conforming(),
                    .problems = report.problems,
                    .reader = .{
                        .accepts = report.reader.maybe_error_name == null,
                        .@"error" = report.reader.maybe_error_name,
                        .line = report.reader.line,
                        .column = report.reader.column,
                    },
                },
            );
        }
        else
        {
            defer report.deinit();
            if (!args.quiet)
            {
                try write_text(out, filepath, report);
            }
        }
    }

    if (args.json and !args.quiet)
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
