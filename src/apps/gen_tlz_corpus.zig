//! Regenerate the TLZ conformance corpus (see `tlz_corpus.zig`):
//! `zig build run-gen-tlz-corpus [-- directory]`, by default into
//! `test_files/tlz_conformance`.

const std = @import("std");

const otio = @import("opentimelineio");

const tlz_corpus = otio.serialization.tlz_corpus;

pub fn main(
    init: std.process.Init,
) !void
{
    const allocator = init.gpa;
    const io = init.io;

    var arg_iter = init.minimal.args.iterate();
    _ = arg_iter.skip();
    const dir_path: []const u8 = arg_iter.next() orelse tlz_corpus.CORPUS_DIR;

    try std.Io.Dir.cwd().createDirPath(io, dir_path);
    var dir = try std.Io.Dir.cwd().openDir(io, dir_path, .{});
    defer dir.close(io);

    try tlz_corpus.generate(allocator, io, dir, dir_path);
    std.log.info(
        "Wrote {d} bundles and {s} to {s}",
        .{ tlz_corpus.CASES.len, tlz_corpus.EXPECTED_FILE, dir_path },
    );
}
