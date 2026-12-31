//! Print a `tree` like ascii diagram of the structure of an OTIO document

const std = @import("std");
const builtin = @import("builtin");

const string = @import("string_stuff");
const otio = @import("opentimelineio");

/// Parsed command line arguments
const ParsedArgs = struct {
    files: []const []const u8,
    use_ascii: bool,
    show_metadata: bool,
};

/// parse the commandline arguments and setup the state
fn _parse_args(
    allocator: std.mem.Allocator,
    args: std.process.Args,
) !ParsedArgs
{
    var arg_iter = args.iterate();

    // ignore the app name, always first in args
    _ = arg_iter.skip();

    var files_to_view: std.ArrayList([]const u8) = .empty;
    defer files_to_view.deinit(allocator);

    var use_ascii = false;
    var show_metadata = false;

    // read all the filepaths from the commandline
    while (arg_iter.next())
        |nextarg|
    {
        const fpath: [:0]const u8 = nextarg;

        if (
            string.eql_latin_s8(fpath, "--help")
            or (string.eql_latin_s8(fpath, "-h"))
        )
        {
            usage("");
        }

        if (
            string.eql_latin_s8(fpath, "--ascii")
            or (string.eql_latin_s8(fpath, "-a"))
        )
        {
            use_ascii = true;
            continue;
        }

        if (
            string.eql_latin_s8(fpath, "--show-metadata")
            or (string.eql_latin_s8(fpath, "-m"))
        )
        {
            show_metadata = true;
            continue;
        }

        try files_to_view.append(allocator, fpath);
    }

    return .{
        .files = try files_to_view.toOwnedSlice(allocator),
        .use_ascii = use_ascii,
        .show_metadata = show_metadata,
    };
}

/// Usage message for argument parsing.
pub fn usage(
    msg: []const u8,
) void
{
    std.debug.print(
        \\
        \\Display an ASCII diagram of the hierarchy of an OpenTimelineIO file.
        \\
        \\Supports timeline files (.otio, .tla, .tlb, .tlz) and collection
        \\ files (.tlca, .tlcb).
        \\
        \\usage:
        \\  otio-hierarchy-view [options] path/to/somefile.otio
        \\
        \\Options:
        \\  -h, --help           Print this message and exit
        \\  -a, --ascii          Use ASCII characters (+, -, |) instead of Unicode box-drawing
        \\  -m, --show-metadata  Display metadata present on clips (off by default)
        \\
        \\{s}
        ,
        .{msg},
    );

    std.process.exit(1);
}

pub fn main(
    init: std.process.Init,
) !void
{
    const allocator = init.gpa;
    const io = init.io;

    const parsed_args = try _parse_args(allocator, init.minimal.args);
    defer allocator.free(parsed_args.files);

    if (parsed_args.files.len == 0)
    {
        usage("Error: No input files specified.");
    }

    const options: otio.hierarchy_text_render.Options = .{
        .chars = if (parsed_args.use_ascii) .ascii else .unicode,
        .show_metadata = parsed_args.show_metadata,
    };

    var stdout_buffer: [16 * 1024]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(io, &stdout_buffer);
    const out = &stdout_writer.interface;
    defer out.flush() catch {};

    for (parsed_args.files)
        |filepath|
    {
        var handle = (
            otio.read_from_file(
                allocator,
                io,
                filepath,
                .{
                    .content_filter = (
                        if (parsed_args.show_metadata) .all
                        else .all_except_metadata
                    ),
                },
            )
            catch |err| {
                std.log.err(
                    "Failed to read file '{s}': {t}",
                    .{ filepath, err },
                );
                continue;
            }
        );
        defer handle.deinit(allocator);

        // prefixes for nested lines are allocated per file
        var arena: std.heap.ArenaAllocator = .init(allocator);
        defer arena.deinit();

        const kind = if (handle == .collection) "Collection" else "Timeline";
        try out.print(
            "\n{s}\n {s} Hierarchy: {s}\n{s}\n\n",
            .{
                options.chars.header_line,
                kind,
                filepath,
                options.chars.header_line,
            },
        );
        switch (handle) {
            .timeline => |timeline|
                try otio.hierarchy_text_render.render_timeline(
                    arena.allocator(),
                    out,
                    timeline,
                    options,
                ),
            .collection => |collection|
                try otio.hierarchy_text_render.render_collection(
                    arena.allocator(),
                    out,
                    collection,
                    options,
                ),
            else => unreachable,
        }
        try out.writeAll("\n");
        try out.flush();
    }
}
