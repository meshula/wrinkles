//! Clip and media bounds as written in files: continuous seconds, or
//! discrete sample indices of the media's discrete partition (see
//! `schema.BoundsWritePolicy`).  The API always expresses bounds as
//! continuous intervals; the policy is re-derived from the file on read.

const std = @import("std");

const opentime = @import("opentime");
const sampling = @import("sampling");

const schema = @import("../schema.zig");

/// Bounds as stored in a file.
pub const FileBounds = union(enum) {
    continuous: [2]f64,
    discrete: [2]sampling.sample_index_t,
};

/// The file form of `maybe_interval` under `policy`: discrete if the
/// policy asks for it (or is `.automatic` and there is a discrete
/// partition), continuous otherwise.
pub fn to_file(
    maybe_interval: ?opentime.ContinuousInterval,
    maybe_discrete_partition: ?sampling.SampleIndexGenerator,
    policy: schema.BoundsWritePolicy,
) error{DiscretePartitionRequired}!?FileBounds
{
    const interval = maybe_interval orelse return null;

    const use_discrete = switch (policy) {
        .automatic => maybe_discrete_partition != null,
        .discrete => true,
        .continuous => false,
    };
    if (!use_discrete)
    {
        return .{
            .continuous = .{ interval.start.as(f64), interval.end.as(f64) },
        };
    }

    const sig = (
        maybe_discrete_partition
        orelse return error.DiscretePartitionRequired
    );
    return .{
        .discrete = .{
            sampling.project_instantaneous_cd(sig, interval.start),
            sampling.project_instantaneous_cd(sig, interval.end),
        },
    };
}

/// The interval stored as `maybe_bounds` (discrete bounds need the
/// partition they index).
pub fn from_file(
    maybe_bounds: ?FileBounds,
    maybe_discrete_partition: ?sampling.SampleIndexGenerator,
) error{MissingDiscretePartition}!?opentime.ContinuousInterval
{
    const bounds = maybe_bounds orelse return null;
    return switch (bounds) {
        .continuous => |cont| .{
            .start = opentime.Ordinate.init(cont[0]),
            .end = opentime.Ordinate.init(cont[1]),
        },
        .discrete => |disc| disc_blk: {
            const sig = (
                maybe_discrete_partition
                orelse return error.MissingDiscretePartition
            );
            // the inverse of `project_instantaneous_cd`, which includes the
            // partition's start index
            break :disc_blk .{
                .start = sampling.project_index_dc(sig, disc[0]).start,
                .end = sampling.project_index_dc(sig, disc[1]).start,
            };
        },
    };
}

/// The write policy that reproduces `maybe_bounds` when written again.
pub fn policy_of(
    maybe_bounds: ?FileBounds,
) schema.BoundsWritePolicy
{
    const bounds = maybe_bounds orelse return .automatic;
    return switch (bounds) {
        .continuous => .continuous,
        .discrete => .discrete,
    };
}

test "bounds: discrete bounds round-trip through the partition"
{
    const sig: sampling.SampleIndexGenerator = .{
        .sample_rate_hz = .{ .Integer = 24 },
    };
    const interval = opentime.ContinuousInterval.init(
        .{ .start = 0, .end = 1 },
    );

    const file = (try to_file(interval, sig, .automatic)).?;
    try std.testing.expectEqual(
        @as(sampling.sample_index_t, 24),
        file.discrete[1],
    );
    try std.testing.expectEqual(
        schema.BoundsWritePolicy.discrete,
        policy_of(file),
    );

    const back = (try from_file(file, sig)).?;
    try std.testing.expectEqual(@as(f64, 1), back.end.as(f64));

    try std.testing.expectError(
        error.DiscretePartitionRequired,
        to_file(interval, null, .discrete),
    );
    try std.testing.expectError(
        error.MissingDiscretePartition,
        from_file(file, null),
    );
    try std.testing.expectEqual(
        @as(f64, 1),
        (try to_file(interval, sig, .continuous)).?.continuous[1],
    );

    // a partition starting at a non-zero index round-trips too
    const offset_sig: sampling.SampleIndexGenerator = .{
        .sample_rate_hz = .{ .Integer = 24 },
        .start_index = 1,
    };
    const offset_file = (try to_file(interval, offset_sig, .automatic)).?;
    try std.testing.expectEqual(
        @as(sampling.sample_index_t, 1),
        offset_file.discrete[0],
    );
    const offset_back = (try from_file(offset_file, offset_sig)).?;
    try std.testing.expectEqual(@as(f64, 0), offset_back.start.as(f64));
    try std.testing.expectEqual(@as(f64, 1), offset_back.end.as(f64));
}
