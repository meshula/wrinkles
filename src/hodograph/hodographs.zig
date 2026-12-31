//! Zig wrapper of the hodographs c-library.

const std = @import("std");
const opentime = @import("opentime");
const curve = @import("curve");

/// Two single-precision coordinates shared with the C hodograph routines.
pub const Vector2 = extern struct {
    x: f32,
    y: f32,
};

/// A Bezier polynomial of the given order with room for four control points.
pub const BezierSegment = extern struct {
    order: c_int,
    p: [4]Vector2,
};

/// Compute the derivative curve of a quadratic or cubic Bezier segment.
pub extern fn compute_hodograph(
    b: *const BezierSegment,
) BezierSegment;
/// Return the x-intercept for a line or up to two root parameters for a
/// quadratic. Unused slots are -1.
pub extern fn bezier_roots(
    bz: *const BezierSegment,
) Vector2;
/// Find inflection parameters of a cubic segment. Unused slots are -1.
pub extern fn inflection_points(
    bz: *const BezierSegment,
) Vector2;
/// Split a cubic into r1 and r2. Return false unless t is strictly between 0
/// and 1 and the segment is cubic.
pub extern fn split_bezier(
    bz: *const BezierSegment,
    t: f32,
    r1: *BezierSegment,
    r2: *BezierSegment,
) bool;
/// Evaluate the position on the segment at parameter u.
pub extern fn evaluate_bezier(
    b: *BezierSegment,
    u: f32,
) Vector2;

test "hodograph: simple"
{
    const allocator = std.testing.allocator;

    const crv = try curve.read_curve_json(
        allocator,
        "curves/upside_down_u.curve.json",
    );
    defer crv.deinit(allocator);

    var c_seg: BezierSegment = .{
        .order = 3,
        .p = undefined,
    };

    for (crv.segments[0].points(), 0..)
        |pt, index|
    {
        c_seg.p[index].x = pt.time;
        c_seg.p[index].y = pt.value;
    }

    if (c_seg.p[0].y == c_seg.p[3].y)
    {
        c_seg.p[0].y += 0.0001;
    }

    var hodo = compute_hodograph(&c_seg);
    const roots = bezier_roots(&hodo);

    try std.testing.expectApproxEqAbs(
        0.5,
        roots.x,
        0.00001,
    );
    try std.testing.expectApproxEqAbs(
        roots.y,
        -1,
        0.00001,
    );

    const split_crv = try crv.split_on_critical_points(allocator);
    defer allocator.free(split_crv.segments);

    try std.testing.expectEqual(
        2,
        split_crv.segments.len,
    );
}

test "hodograph: uuuuu"
{
    const allocator = std.testing.allocator;

    const crv = try curve.read_curve_json(
        "curves/upside_down_u.curve.json",
        allocator,
    );
    defer crv.deinit(allocator);

    var seg_list = std.ArrayList(curve.Segment).init(allocator);
    defer seg_list.deinit();

    const u_count: usize = 5;

    try seg_list.appendNTimes(crv.segments[0], u_count);

    const crv_to_split = curve.TimeCurve{ .segments = seg_list.items };

    const split_crv = try crv_to_split.split_on_critical_points(allocator);
    defer allocator.free(split_crv.segments);

    try std.testing.expectEqual(
        u_count * 2,
        split_crv.segments.len,
    );
}

test "hodograph: multisegment curve"
{
    const allocator = std.testing.allocator;

    {
        const crv = try curve.read_curve_json(
            "curves/linear.curve.json",
            allocator,
        );
        defer crv.deinit(allocator);

        try std.testing.expectEqual(
            1,
            crv.segments.len,
        );
        const split_crv = try crv.split_on_critical_points(allocator);
        defer allocator.free(split_crv.segments);

        try std.testing.expectEqual(
            1,
            split_crv.segments.len,
        );
    }

    {
        const crv = try curve.read_curve_json(
            "curves/linear_scurve_u.curve.json",
            allocator,
        );
        defer crv.deinit(allocator);

        try std.testing.expectEqual(
            3,
            crv.segments.len,
        );
        const split_crv = try crv.split_on_critical_points(allocator);
        defer allocator.free(split_crv.segments);

        // 1 segment for the linear, two for the s and 2 for the u
        try std.testing.expectEqual(
            5,
            split_crv.segments.len,
        );
    }
}
