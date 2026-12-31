//! Round trip leak test

const std = @import("std");
const otio = @import("opentimelineio");

/// Read `path` (in its format) and write it as TLA text.
fn as_tla_text(
    allocator: std.mem.Allocator,
    io: std.Io,
    path: []const u8,
) ![]u8
{
    var handle = try otio.serialization.read_from_file(
        allocator,
        io,
        path,
        .{},
    );
    defer handle.deinit(allocator);
    if (handle != .timeline)
    {
        return error.UnexpectedCollection;
    }

    var buffer: std.Io.Writer.Allocating = .init(allocator);
    defer buffer.deinit();
    try otio.serialization.write_to_writer(
        allocator,
        handle,
        &buffer.writer,
        .tla,
        .{},
    );
    return try buffer.toOwnedSlice();
}

/// True if the TLA and TLB files read to the same timeline (the same TLA
/// text when written again).
fn test_roundtrip(
    allocator: std.mem.Allocator,
    io: std.Io,
    tla_path: []const u8,
    tlb_path: []const u8,
) !bool
{
    const from_tla = try as_tla_text(allocator, io, tla_path);
    defer allocator.free(from_tla);
    const from_tlb = try as_tla_text(allocator, io, tlb_path);
    defer allocator.free(from_tlb);
    return std.mem.eql(u8, from_tla, from_tlb);
}

pub fn main(
    init: std.process.Init,
) !void
{
    const io = init.io;

    // Use the General Purpose Allocator with safety checks
    var gpa = std.heap.DebugAllocator(.{}){};

    defer
    {
        const check = gpa.deinit();
        if (check == .leak)
        {
            std.debug.print("\n*** MEMORY LEAK DETECTED ***\n", .{});
        }
        else
        {
            std.debug.print("\n*** NO LEAKS ***\n", .{});
        }
    }
    const allocator = gpa.allocator();

    // Test files to check
    const test_pairs = [_]struct { tla: []const u8, tlb: []const u8 }{
        .{
            .tla = "test_files/just_warp.tla",
            .tlb = "test_files/just_warp.tlb",
        },
        .{
            .tla = "test_files/just_warp_bez.tla",
            .tlb = "test_files/just_warp_bez.tlb",
        },
        .{
            .tla = "test_files/just_transition.tla",
            .tlb = "test_files/just_transition.tlb",
        },
        .{
            .tla = "test_files/just_clip.tla",
            .tlb = "test_files/just_clip.tlb",
        },
        .{
            .tla = "test_files/just_track.tla",
            .tlb = "test_files/just_track.tlb",
        },
        .{
            .tla = "test_files/simple_cut.tla",
            .tlb = "test_files/simple_cut.tlb",
        },
        .{
            .tla = "test_files/simple_cut_with_markers.tla",
            .tlb = "test_files/simple_cut_with_markers.tlb",
        },
        .{
            .tla = "test_files/warp_on_warp.tla",
            .tlb = "test_files/warp_on_warp.tlb",
        },
        .{
            .tla = "otio_sample_data/clip_example.tla",
            .tlb = "otio_sample_data/clip_example.tlb",
        },
        .{
            .tla = "otio_sample_data/transition.tla",
            .tlb = "otio_sample_data/transition.tlb",
        },
    };

    std.debug.print(
        "Testing roundtrip for {d} file pairs...\n\n",
        .{test_pairs.len},
    );

    var passed: usize = 0;
    var failed: usize = 0;

    for (test_pairs)
        |pair|
    {
        // Check if files exist
        std.Io.Dir.cwd().access(io, pair.tla, .{})
        catch {
            std.debug.print("  {s}... SKIP (file not found)\n", .{pair.tla});
            continue;
        };
        std.Io.Dir.cwd().access(io, pair.tlb, .{})
        catch {
            std.debug.print("  {s}... SKIP (tlb not found)\n", .{pair.tla});
            continue;
        };

        const match = (
            test_roundtrip(allocator, io, pair.tla, pair.tlb)
            catch |err| {
                std.debug.print("  {s}... ERROR: {}\n", .{ pair.tla, err });
                failed += 1;
                continue;
            }
        );

        if (match)
        {
            std.debug.print("  {s}... OK\n", .{pair.tla});
            passed += 1;
        }
        else
        {
            std.debug.print("  {s}... MISMATCH\n", .{pair.tla});
            failed += 1;
        }
    }

    std.debug.print(
        "\n=== Results: {d} passed, {d} failed ===\n",
        .{ passed, failed },
    );
}
