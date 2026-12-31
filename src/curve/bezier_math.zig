//! Bezier Math components to use with curves.

const std = @import("std");

const control_point = @import("control_point.zig");
const bezier_curve = @import("bezier_curve.zig");
const linear_curve = @import("linear_curve.zig");
const opentime = @import("opentime");

const U_TYPE = bezier_curve.U_TYPE;

const ALWAYS_USE_DUALS_FINDU = false;

/// Interpolate the output linearly between two control points at input `t`.
pub fn output_at_input_between(
    t: opentime.Ordinate,
    fst: control_point.ControlPoint,
    snd: control_point.ControlPoint,
) opentime.Ordinate
{
    const u = opentime.invlerp(t, fst.in, snd.in);
    return opentime.lerp(u, fst.out, snd.out);
}

/// Interpolate the input linearly between two control points at output `v`.
pub fn input_at_output_between(
    v: opentime.Ordinate,
    fst: control_point.ControlPoint,
    snd: control_point.ControlPoint,
) opentime.Ordinate
{
    const u = opentime.invlerp(v, fst.out, snd.out);
    return opentime.lerp(u, fst.in, snd.in);
}

// dual variety
/// Reduce four dual control points to three by interpolating adjacent pairs.
pub fn segment_reduce4_dual(
    u: opentime.Dual_Ord,
    segment: [4]control_point.Dual_CP,
) [4]control_point.Dual_CP
{
    return .{
        opentime.lerp(u, segment[0], segment[1]),
        opentime.lerp(u, segment[1], segment[2]),
        opentime.lerp(u, segment[2], segment[3]),
        .zero_zero,
    };
}

/// Reduce the first three dual points to two, preserving their derivatives.
pub fn segment_reduce3_dual(
    u: opentime.Dual_Ord,
    segment: [4]control_point.Dual_CP,
) [4]control_point.Dual_CP
{
    return .{
        opentime.lerp(u, segment[0], segment[1]),
        opentime.lerp(u, segment[1], segment[2]),
        .zero_zero,
        .zero_zero,
    };
}

/// Interpolate the first two dual points and zero the unused slots.
pub fn segment_reduce2_dual(
    u: opentime.Dual_Ord,
    segment: [4]control_point.Dual_CP,
) [4]control_point.Dual_CP
{
    return .{
        opentime.lerp(u, segment[0], segment[1]),
        .zero_zero,
        .zero_zero,
        .zero_zero,
    };
}

/// Perform one de Casteljau step from four control points to three.
pub fn segment_reduce4(
    u: opentime.Ordinate,
    segment: bezier_curve.Bezier.Segment,
) bezier_curve.Bezier.Segment
{
    return .{
        .p0 = opentime.lerp(u, segment.p0, segment.p1),
        .p1 = opentime.lerp(u, segment.p1, segment.p2),
        .p2 = opentime.lerp(u, segment.p2, segment.p3),
        .p3 = .zero,
    };
}

/// Interpolate the first three control points to produce two points.
pub fn segment_reduce3(
    u: opentime.Ordinate,
    segment: bezier_curve.Bezier.Segment,
) bezier_curve.Bezier.Segment
{
    return .{
        .p0 = opentime.lerp(u, segment.p0, segment.p1),
        .p1 = opentime.lerp(u, segment.p1, segment.p2),
        .p2 = .zero,
        .p3 = .zero,
    };
}

/// Interpolate the first two points into p0 and zero the remaining points.
pub fn segment_reduce2(
    u: opentime.Ordinate,
    segment: bezier_curve.Bezier.Segment,
) bezier_curve.Bezier.Segment
{
    return .{
        .p0 = opentime.lerp(u, segment.p0, segment.p1),
        .p1 = .zero,
        .p2 = .zero,
        .p3 = .zero,
    };
}

/// Evaluate a scalar cubic Bezier whose first control value is zero.
pub fn _bezier0(
    unorm: opentime.Ordinate,
    p2: opentime.Ordinate,
    p3: opentime.Ordinate,
    p4: opentime.Ordinate,
) opentime.Ordinate
{
    return opentime.eval(
        (
            // zig fmt: off
            "u*u*u * p4"
            ++ " - (p3 * u*u*zmo*3.0)"
            ++ " + (p2 * 3.0 * u * zmo * zmo)"
            // zig fmt: on
        ),
        .{
            .u = unorm,
            .zmo = unorm.sub(1),
            .p2 = p2,
            .p3 = p3,
            .p4 = p4,
        },
    );
    // const p1 = 0.0;
    // const z = unorm;
    // const z2 = z*z;
    // const z3 = z2*z;
    //
    // const zmo = z-1.0;
    // const zmo2 = zmo*zmo;
    // const zmo3 = zmo2*zmo;
    //
    // return (p4 * z3)
    //     - (p3 * (3.0*z2*zmo))
    //     + (p2 * (3.0*z*zmo2))
    //     - (p1 * zmo3);
}

/// Evaluate a zero-start cubic Bezier using dual arithmetic.
pub fn _bezier0_dual(
    unorm: opentime.Dual_Ord,
    p2: opentime.Ordinate,
    p3: opentime.Ordinate,
    p4: opentime.Ordinate,
) opentime.Dual_Ord
{
    // original math (p1 = 0, so last term falls out)
    // return (p4 * z3)
    //     - (p3 * (3.0*z2*zmo))
    //     + (p2 * (3.0*z*zmo2))
    //     - (p1 * zmo3);
    return opentime.eval(
        (
            // zig fmt: off
            "u*u*u * p4"
            ++ " - (p3 * u*u*zmo*3.0)"
            ++ " + (p2 * 3.0 * u * zmo * zmo)"
            // zig fmt: on
        ),
        .{
            .u = unorm,
            .zmo = unorm.add(opentime.Dual_Ord.init(-1.0)),
            .p2 = opentime.Dual_Ord.init(p2),
            .p3 = opentime.Dual_Ord.init(p3),
            .p4 = opentime.Dual_Ord.init(p4),
        },
    );
}

///
/// Given x in the interval [0, p3], and a monotonically nondecreasing
/// 1-D Bezier bezier_curve, B(u), with control points (0, p1, p2, p3), find
/// u so that B(u) == x.
///
pub fn _findU(
    x: opentime.Ordinate,
    p1: opentime.Ordinate,
    p2: opentime.Ordinate,
    p3: opentime.Ordinate,
) U_TYPE
{
    const MAX_ABS_ERROR = opentime.Ordinate.init(
        std.math.floatEps(opentime.Ordinate.InnerType) * 2.0,
    );
    const MAX_ITERATIONS: u8 = 45;

    if (opentime.lteq(x, opentime.Ordinate.zero))
    {
        return 0;
    }

    if (opentime.gteq(x, p3))
    {
        return 1;
    }

    var _u1 = opentime.Ordinate.zero;
    var _u2 = opentime.Ordinate.zero;

    var x1 = x.neg(); // same as: bezier0 (0, p1, p2, p3) - x;
    // same as: bezier0 (1, p1, p2, p3) - x;
    var x2 = opentime.eval("p3 - x", .{ .p3 = p3, .x = x });
    {
        const _u3 = opentime.eval(
            "ONE - (x2 / (x2 - x1))",
            .{ .ONE = opentime.Ordinate.one, .x2 = x2, .x1 = x1 },
        );
        const x3 = (
            _bezier0(
                _u3,
                p1,
                p2,
                p3,
            ).sub(x)
        );

        if (x3.eql(0))
        {
            return _u3.as(U_TYPE);
        }

        if (x3.lt(0))
        {
            if (opentime.Ordinate.one.sub(_u3).lteq(MAX_ABS_ERROR))
            {
                if (x2.lt(x3.neg()))
                {
                    return 1.0;
                }

                return _u3.as(U_TYPE);
            }

            _u1 = opentime.Ordinate.one;
            x1 = x2;
        }
        else
        {
            _u1 = opentime.Ordinate.zero;

            x1 = opentime.eval(
                "x1 * x2 / (x2 + x3)",
                .{ .x1 = x1, .x2 = x2, .x3 = x3 },
            );

            if (_u3.lteq(MAX_ABS_ERROR))
            {
                if (x1.neg().lt(x3))
                {
                    return 0.0;
                }

                return _u3.as(U_TYPE);
            }
        }
        _u2 = _u3;
        x2 = x3;
    }

    var i: u8 = MAX_ITERATIONS - 1;

    while (i > 0)
        : (i -= 1)
    {
        const _u3: opentime.Ordinate = opentime.eval(
            "_u2 - x2 * ((_u2 - _u1) / (x2 - x1))",
            .{ ._u2 = _u2, .x2 = x2, ._u1 = _u1, .x1 = x1 },
        );
        const x3 = _bezier0(_u3, p1, p2, p3).sub(x);

        if (x3.eql(0))
        {
            return _u3.as(U_TYPE);
        }

        if (x2.mul(x3).lteq(0))
        {
            _u1 = _u2;
            x1 = x2;
        }
        else
        {
            x1 = opentime.eval(
                "x1 * x2 / (x2 + x3)",
                .{ .x1 = x1, .x2 = x2, .x3 = x3 },
            );
        }

        _u2 = _u3;
        x2 = x3;

        if (_u2.gt(_u1))
        {
            if (_u2.sub(_u1).lteq(MAX_ABS_ERROR))
            {
                break;
            }
        }
        else
        {
            if (_u1.sub(_u2).lteq(MAX_ABS_ERROR))
            {
                break;
            }
        }
    }

    if (x1.lt(0))
    {
        x1 = x1.neg();
    }
    if (x2.lt(0))
    {
        x2 = x2.neg();
    }

    if (x1.lt(x2))
    {
        return _u1.as(U_TYPE);
    }

    return _u2.as(U_TYPE);
}

fn first_valid_root(
    possible_roots: []const opentime.Dual_Ord,
) opentime.Dual_Ord
{
    for (possible_roots)
        |root|
    {
        if (
            opentime.Ordinate.zero.lteq(root.r)
            and root.r.lteq(opentime.Ordinate.one)
        )
        {
            return root;
        }
    }

    return possible_roots[0];
}

/// cube root function yielding real roots
inline fn crt(
    v: opentime.Dual_Ord,
) opentime.Dual_Ord
{
    if (v.r.lt(0))
    {
        return ((v.neg()).pow(1.0 / 3.0)).neg();
    }
    else
    {
        return (v.pow(1.0 / 3.0));
    }
}

/// calculate the actual order of the bezier.  IE if its linear, return 1,
/// quadratic return 2, cubic return 3.
pub fn actual_order(
    p0: opentime.Ordinate,
    p1: opentime.Ordinate,
    p2: opentime.Ordinate,
    p3: opentime.Ordinate,
) !u8
{
    const d = opentime.eval(
        "(-pa) + (pb * 3.0) - (pc * 3.0) + pd",
        .{
            .pa = p0,
            .pb = p1,
            .pc = p2,
            .pd = p3,
        },
    );

    const a = opentime.eval(
        // "(pa * 3.0) - (pb * 6.0) + (pc * 3.0)",
        "pa * 3.0 - pb * 6.0 + pc * 3.0",
        .{
            .pa = p0,
            .pb = p1,
            .pc = p2,
        },
    );

    const b = opentime.eval(
        "(-pa * 3.0) + (pb * 3.0)",
        .{
            .pa = p0,
            .pb = p1,
        },
    );

    if (opentime.lt(d.abs(), opentime.Ordinate.epsilon))
    {
        // not cubic
        if (opentime.lt(a.abs(), opentime.Ordinate.epsilon))
        {
            // linear
            if (opentime.lt(b.abs(), opentime.Ordinate.epsilon))
            {
                return error.NoSolution;
            }

            return 1;
        }
        return 2;
    }

    return 3;
}

test "bezier_math: actual_order: linear"
{
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    const crv = try bezier_curve.read_curve_json(
        allocator,
        io,
        "curves/linear.curve.json",
    );
    defer std.testing.allocator.free(crv.segments);

    const seg = crv.segments[0];

    try std.testing.expectEqual(
        1,
        try actual_order(
            seg.p0.in,
            seg.p1.in,
            seg.p2.in,
            seg.p3.in,
        ),
    );
    try std.testing.expectEqual(
        1,
        try actual_order(
            seg.p0.out,
            seg.p1.out,
            seg.p2.out,
            seg.p3.out,
        ),
    );
}

test "bezier_math: actual_order: quadratic"
{
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    const crv = try bezier_curve.read_curve_json(
        allocator,
        io,
        "curves/upside_down_u.curve.json",
    );
    defer std.testing.allocator.free(crv.segments);

    const seg = crv.segments[0];

    // cubic over time
    try std.testing.expectEqual(
        @as(u8, 3),
        try actual_order(seg.p0.in, seg.p1.in, seg.p2.in, seg.p3.in),
    );
    // quadratic over value
    try std.testing.expectEqual(
        @as(u8, 2),
        try actual_order(seg.p0.out, seg.p1.out, seg.p2.out, seg.p3.out),
    );
}

test "bezier_math: actual_order: cubic"
{
    const io = std.testing.io;

    const crv = try bezier_curve.read_curve_json(
        std.testing.allocator,
        io,
        "curves/scurve_extreme.curve.json",
    );
    defer std.testing.allocator.free(crv.segments);

    const seg = crv.segments[0];

    try std.testing.expectEqual(
        @as(u8, 3),
        try actual_order(seg.p0.in, seg.p1.in, seg.p2.in, seg.p3.in),
    );
    try std.testing.expectEqual(
        @as(u8, 3),
        try actual_order(seg.p0.out, seg.p1.out, seg.p2.out, seg.p3.out),
    );
}

/// Invert a zero-start cubic and track the parameter derivative with respect
/// to x.
pub fn find_u_dual3(
    x_ord_in: opentime.Ordinate,
    p1_ord: opentime.Ordinate,
    p2_ord: opentime.Ordinate,
    p3_ord: opentime.Ordinate,
) opentime.Dual_Ord
{
    const x_ord = opentime.max(
        opentime.min(p3_ord, x_ord_in),
        opentime.Ordinate.init(0),
    );

    const x = opentime.Dual_Ord.init_ri(x_ord, opentime.Ordinate.one);
    const p1 = opentime.Dual_Ord.init(p1_ord);
    const p2 = opentime.Dual_Ord.init(p2_ord);
    const p3 = opentime.Dual_Ord.init(p3_ord);

    const MAX_ABS_ERROR = opentime.Ordinate.init(
        std.math.floatEps(opentime.Ordinate.InnerType) * 2.0,
    );
    const MAX_ITERATIONS: u8 = 45;

    // if (x.lteq(opentime.Ordinate.ZERO)) {
    //     return opentime.Dual_Ord.zero_zero;
    // }
    //
    // if (x.gteq(p3)) {
    //     return opentime.Dual_Ord.ONE_ZERO;
    // }

    var _u1 = opentime.Dual_Ord.zero_zero;
    var _u2 = opentime.Dual_Ord.zero_zero;

    var x1 = x.neg(); // same as: bezier0 (0, p1, p2, p3) - x;
    // same as: bezier0 (1, p1, p2, p3) - x;
    var x2 = opentime.eval("p3 - x", .{ .p3 = p3, .x = x });
    {
        const _u3 = opentime.eval(
            "ONE - (x2 / (x2 - x1))",
            .{ .ONE = opentime.Dual_Ord.one_zero, .x2 = x2, .x1 = x1 },
        );
        const x3 = (
            _bezier0_dual(
                _u3,
                p1.r,
                p2.r,
                p3.r,
            ).sub(x)
        );

        if (x3.eql(0))
        {
            return _u3;
        }

        if (x3.lt(0))
        {
            if (opentime.Dual_Ord.one_zero.sub(_u3).lteq(MAX_ABS_ERROR))
            {
                // if (x2.lt(x3.neg())) {
                //     return opentime.Dual_Ord.ONE_ZERO;
                // }

                return _u3;
            }

            _u1 = opentime.Dual_Ord.one_zero;
            x1 = x2;
        }
        else
        {
            _u1 = opentime.Dual_Ord.zero_zero;
            x1 = opentime.eval(
                "x1 * x2 / (x2 + x3)",
                .{ .x1 = x1, .x2 = x2, .x3 = x3 },
            );

            if (_u3.lteq(MAX_ABS_ERROR))
            {
                // if (x1.neg().lt(x3)) {
                //     return opentime.Dual_Ord.zero_zero;
                // }
                //
                return _u3;
            }
        }
        _u2 = _u3;
        x2 = x3;
    }

    var i: u8 = MAX_ITERATIONS - 1;

    while (i > 0)
        : (i -= 1)
    {
        const _u3: opentime.Dual_Ord = opentime.eval(
            "_u2 - x2 * ((_u2 - _u1) / (x2 - x1))",
            .{ ._u2 = _u2, .x2 = x2, ._u1 = _u1, .x1 = x1 },
        );
        const x3 = _bezier0_dual(_u3, p1.r, p2.r, p3.r).sub(x);

        if (x3.eql(0))
        {
            return _u3;
        }

        if (x2.mul(x3).lteq(0))
        {
            _u1 = _u2;
            x1 = x2;
        }
        else
        {
            x1 = opentime.eval(
                "x1 * x2 / (x2 + x3)",
                .{ .x1 = x1, .x2 = x2, .x3 = x3 },
            );
        }

        _u2 = _u3;
        x2 = x3;

        if (_u2.gt(_u1))
        {
            if (_u2.sub(_u1).lteq(MAX_ABS_ERROR))
            {
                break;
            }
        }
        else
        {
            if (_u1.sub(_u2).lteq(MAX_ABS_ERROR))
            {
                break;
            }
        }
    }

    if (x1.lt(0))
    {
        x1 = x1.neg();
    }
    if (x2.lt(0))
    {
        x2 = x2.neg();
    }

    if (x1.lt(x2))
    {
        return _u1;
    }

    return _u2;
}

/// Given x in the interval [p0, p3], and a monotonically nondecreasing
/// 1-D Bezier bezier_curve, B(u), with control points (p0, p1, p2, p3), find
/// u so that B(u) == x.
pub fn find_u(
    x: opentime.Ordinate,
    p0: opentime.Ordinate,
    p1: opentime.Ordinate,
    p2: opentime.Ordinate,
    p3: opentime.Ordinate,
) U_TYPE
{
    if (ALWAYS_USE_DUALS_FINDU)
    {
        return find_u_dual(x, p0, p1, p2, p3).r.as(U_TYPE);
    }
    else
    {
        return _findU(x.sub(p0), p1.sub(p0), p2.sub(p0), p3.sub(p0));
    }
}

/// Invert a cubic after translating its first control value to zero.
pub fn find_u_dual(
    x: opentime.Ordinate,
    p0: opentime.Ordinate,
    p1: opentime.Ordinate,
    p2: opentime.Ordinate,
    p3: opentime.Ordinate,
) opentime.Dual_Ord
{
    return find_u_dual3(x.sub(p0), p1.sub(p0), p2.sub(p0), p3.sub(p0));
}

test "bezier_math: opentime.lerp"
{
    const fst = control_point.ControlPoint.init(.{ .in = 0, .out = 0 });
    const snd = control_point.ControlPoint.init(.{ .in = 1, .out = 1 });

    try opentime.expect_ordinate_equal(0, opentime.lerp(0, fst, snd).out);
    try opentime.expect_ordinate_equal(
        0.25,
        opentime.lerp(0.25, fst, snd).out,
    );
    try opentime.expect_ordinate_equal(0.5, opentime.lerp(0.5, fst, snd).out);
    try opentime.expect_ordinate_equal(
        0.75,
        opentime.lerp(0.75, fst, snd).out,
    );

    try opentime.expect_ordinate_equal(0, opentime.lerp(0, fst, snd).in);
    try opentime.expect_ordinate_equal(0.25, opentime.lerp(0.25, fst, snd).in);
    try opentime.expect_ordinate_equal(0.5, opentime.lerp(0.5, fst, snd).in);
    try opentime.expect_ordinate_equal(0.75, opentime.lerp(0.75, fst, snd).in);

    // dual opentime.lerp test
    {
        const d_u = opentime.Dual_Ord.init_ri(0.25, 1);
        const p1 = opentime.Dual_Ord.init(10);
        const p2 = opentime.Dual_Ord.init(20);

        const measured = opentime.lerp(d_u, p1, p2);

        try opentime.expect_ordinate_equal(12.5, measured.r);

        try opentime.expect_ordinate_equal(
            10.0,
            measured.i,
        );

        // a * ((-u) + 1) + (b * u)
        const algebraic = (((d_u.neg().add(1)).mul(p1)).add(d_u.mul(p2)));

        try opentime.expect_ordinate_equal(algebraic.r, measured.r);

        try opentime.expect_ordinate_equal(
            algebraic.i,
            measured.i,
        );

        try opentime.expect_ordinate_equal(
            10.0,
            algebraic.i,
        );
    }
}

test "bezier_math: find_u"
{
    try opentime.util.expect_approx_eql(
        0.0,
        find_u(
            opentime.Ordinate.init(0),
            opentime.Ordinate.init(0),
            opentime.Ordinate.init(1),
            opentime.Ordinate.init(2),
            opentime.Ordinate.init(3),
        ),
    );
    // oopentime.expect_ordinate_equal mped in u
    try opentime.util.expect_approx_eql(
        0,
        find_u(
            opentime.Ordinate.init(-1),
            opentime.Ordinate.init(0),
            opentime.Ordinate.init(1),
            opentime.Ordinate.init(2),
            opentime.Ordinate.init(3),
        ),
    );
    try opentime.util.expect_approx_eql(
        1,
        find_u(
            opentime.Ordinate.init(4),
            opentime.Ordinate.init(0),
            opentime.Ordinate.init(1),
            opentime.Ordinate.init(2),
            opentime.Ordinate.init(3),
        ),
    );
}

test "bezier_math: _bezier0 matches _bezier0_dual"
{
    const test_data = [_][4]opentime.Ordinate.InnerType{
        [4]opentime.Ordinate.InnerType{ 0, 1, 2, 3 },
    };

    for (test_data)
        |t|
    {
        var x = opentime.Ordinate.init(t[0]);
        const t1 = opentime.Ordinate.init(t[1]);
        const t2 = opentime.Ordinate.init(t[2]);
        const t3 = opentime.Ordinate.init(t[3]);
        while (opentime.lt(x, t3))
            : (x = x.add(0.01))
        {
            errdefer std.log.err("Error on loop: {f}\n", .{x});
            try opentime.expect_ordinate_equal(
                _bezier0(x, t1, t2, t3),
                _bezier0_dual(
                    .{ .r = x, .i = opentime.Ordinate.one },
                    t1,
                    t2,
                    t3,
                ).r,
            );
        }
    }
}

test "bezier_math: find_u_dual matches find_u"
{
    const t0 = opentime.Ordinate.init(0);
    const t1 = opentime.Ordinate.init(1);
    const t1_n = opentime.Ordinate.init(-1);
    const t2 = opentime.Ordinate.init(2);
    const t3 = opentime.Ordinate.init(3);

    const t05 = opentime.Ordinate.init(0.5);
    const t05_n = opentime.Ordinate.init(-0.5);

    try std.testing.expectEqual(
        opentime.Ordinate.init(0),
        find_u_dual(t0, t0, t1, t2, t3).r,
    );
    try std.testing.expectEqual(
        opentime.Ordinate.init(1.0 / 6.0),
        find_u_dual(t05, t0, t1, t2, t3).r,
    );

    try opentime.expect_ordinate_equal(
        opentime.Ordinate.init(1.0 / 3.0),
        find_u_dual(t0, t0, t1, t2, t3).i,
    );
    try opentime.expect_ordinate_equal(
        opentime.Ordinate.init(1.0 / 3.0),
        find_u_dual(t05, t0, t1, t2, t3).i,
    );

    try opentime.expect_ordinate_equal(
        opentime.Ordinate.init(0),
        find_u_dual(t1_n, t1_n, t0, t1, t2).r,
    );
    try opentime.expect_ordinate_equal(
        opentime.Ordinate.init(1.0 / 6.0),
        find_u_dual(t05_n, t1_n, t0, t1, t2).r,
    );

    try opentime.expect_ordinate_equal(
        opentime.Ordinate.init(1.0 / 3.0),
        find_u_dual(t0, t1_n, t0, t1, t2).i,
    );
    try opentime.expect_ordinate_equal(
        opentime.Ordinate.init(1.0 / 3.0),
        find_u_dual(t05_n, t1_n, t0, t1, t2).i,
    );

    {
        const test_data = [_][4]opentime.Ordinate.InnerType{
            .{ 0.0, 1.0, 2.0, 3.0 },
        };

        // sweep values in range and make sure that find_u and find_u_dual
        // match
        for (test_data)
            |t|
        {
            var x = t[0];
            while (x < t[3])
                : (x += 0.01)
            {
                errdefer std.log.err("Error on loop: {}\n", .{x});
                try opentime.expect_ordinate_equal(
                    find_u(
                        opentime.Ordinate.init(x),
                        opentime.Ordinate.init(t[0]),
                        opentime.Ordinate.init(t[1]),
                        opentime.Ordinate.init(t[2]),
                        opentime.Ordinate.init(t[3]),
                    ),
                    find_u_dual(
                        opentime.Ordinate.init(x),
                        opentime.Ordinate.init(t[0]),
                        opentime.Ordinate.init(t[1]),
                        opentime.Ordinate.init(t[2]),
                        opentime.Ordinate.init(t[3]),
                    ).r,
                );
            }
        }
    }

    // out of range values are clamped in u
    try opentime.expect_ordinate_equal(
        0,
        find_u_dual(
            opentime.Ordinate.init(-1),
            opentime.Ordinate.init(0),
            opentime.Ordinate.init(1),
            opentime.Ordinate.init(2),
            opentime.Ordinate.init(3),
        ).r,
    );
    try opentime.expect_ordinate_equal(
        1,
        find_u_dual(
            opentime.Ordinate.init(4),
            opentime.Ordinate.init(0),
            opentime.Ordinate.init(1),
            opentime.Ordinate.init(2),
            opentime.Ordinate.init(3),
        ).r,
    );
}

test "bezier_math: dydx matches expected at endpoints"
{
    var seg: bezier_curve.Bezier.Segment = .{
        .p0 = control_point.ControlPoint.init(.{ .in = 0, .out = 0 }),
        .p1 = control_point.ControlPoint.init(.{ .in = 0, .out = 1 }),
        .p2 = control_point.ControlPoint.init(.{ .in = 1, .out = 1 }),
        .p3 = control_point.ControlPoint.init(.{ .in = 1, .out = 0 }),
    };

    const test_data = struct {
        r: opentime.Ordinate.InnerType,
        e_dydu: opentime.Ordinate.InnerType,
    };
    const tests = [_]test_data{
        .{
            .r = 0.0,
            .e_dydu = 0.0,
        },
        .{
            .r = 0.25,
            .e_dydu = 1.125,
        },
        .{
            .r = 0.5,
            .e_dydu = 1.5,
        },
        .{
            .r = 0.75,
            .e_dydu = 1.125,
        },
        .{
            .r = 1.0,
            .e_dydu = 0,
        },
    };

    for (tests, 0..)
        |t, test_ind|
    {
        errdefer std.debug.print(
            "Error on iteration: {d}\n  r: {d} e_dydu: {d}\n",
            .{ test_ind, t.r, t.e_dydu },
        );

        const u_zero_dual = seg.eval_at_dual(
            .{ .r = opentime.Ordinate.init(t.r), .i = opentime.Ordinate.one },
        );
        try opentime.expect_ordinate_equal(
            opentime.Ordinate.init(t.e_dydu),
            u_zero_dual.i.in,
        );
    }

    const x_zero_dual = seg.output_at_input_dual(seg.p0.in);

    try opentime.expect_ordinate_equal(
        seg.p0.out,
        x_zero_dual.r.out,
    );

    try opentime.expect_ordinate_equal(
        seg.p1.in.sub(seg.p0.in),
        x_zero_dual.i.in,
    );
}

test "bezier_math: find_u for upside down u"
{
    const seg = bezier_curve.Bezier.Segment.init_f32(
        .{
            .p0 = .{ .in = -0.5, .out = -0.5 },
            .p1 = .{ .in = -0.5, .out = 0.5 },
            .p2 = .{ .in = 0.5, .out = 0.5 },
            .p3 = .{ .in = 0.5, .out = -0.5 },
        },
    );

    const u_zero_dual = seg.find_u_input_dual(seg.p0.in);
    try opentime.expect_ordinate_equal(0, u_zero_dual.r);

    const half_x = opentime.lerp(0.5, seg.p0.in, seg.p3.in);
    const u_half_dual = seg.find_u_input_dual(half_x);

    // u_half_dual = (u, du/dx)
    try opentime.expect_ordinate_equal(
        0.5,
        u_half_dual.r,
    );
    try opentime.expect_ordinate_equal(
        1.0,
        u_half_dual.i,
    );

    const u_one_dual = seg.find_u_input_dual(seg.p3.in);
    try opentime.expect_ordinate_equal(1, u_one_dual.r);
}

test "bezier_math: derivative at 0 for linear bezier_curve"
{
    const allocator = std.testing.allocator;

    const crv = try bezier_curve.Bezier.init_from_start_end(
        allocator,
        control_point.ControlPoint.init(
            .{
                .in = -0.5,
                .out = -0.5,
            },
        ),
        control_point.ControlPoint.init(
            .{
                .in = 0.5,
                .out = 0.5,
            },
        ),
    );
    defer allocator.free(crv.segments);

    try std.testing.expectEqual(1, crv.segments.len);

    const seg_0 = crv.segments[0];

    // test that eval_at_dual gets the same result
    {
        const u_zero_dual = seg_0.eval_at_dual(
            opentime.Dual_Ord.init_ri(0, 1),
        );
        const u_half_dual = seg_0.eval_at_dual(
            opentime.Dual_Ord.init_ri(0.5, 1),
        );

        try opentime.expect_ordinate_equal(u_zero_dual.i.in, u_half_dual.i.in);
        try opentime.expect_ordinate_equal(
            u_zero_dual.i.out,
            u_half_dual.i.out,
        );
    }

    // find_u dual comparison
    {
        const u_zero_dual = seg_0.find_u_input_dual(seg_0.p0.in);
        const u_third_dual = seg_0.find_u_input_dual(seg_0.p1.in);
        const u_one_dual = seg_0.find_u_input_dual(seg_0.p3.in);

        // known 0 values
        try opentime.expect_ordinate_equal(0, u_zero_dual.r);
        try opentime.expect_ordinate_equal(1, u_one_dual.r);

        // derivative should be the same
        try opentime.expect_ordinate_equal(1, u_zero_dual.i);
        try opentime.expect_ordinate_equal(1, u_third_dual.i);
        try opentime.expect_ordinate_equal(1, u_one_dual.i);
    }

    {
        const x_zero_dual = seg_0.output_at_input_dual(crv.segments[0].p0.in);
        const x_third_dual = seg_0.output_at_input_dual(crv.segments[0].p1.in);

        try opentime.expect_ordinate_equal(
            x_zero_dual.i.in,
            x_third_dual.i.in,
        );
        try opentime.expect_ordinate_equal(
            x_zero_dual.i.out,
            x_third_dual.i.out,
        );
    }
}

/// Return crv normalized into the space provided.
///
/// Caller owns memory of new curve.
pub fn normalized_to(
    allocator: std.mem.Allocator,
    /// Curve to normalize.
    crv: bezier_curve.Bezier,
    min_point: control_point.ControlPoint,
    max_point: control_point.ControlPoint,
) !bezier_curve.Bezier
{
    // return input, bezier_curve is empty
    if (crv.segments.len == 0)
    {
        return .empty;
    }

    const src_extents = crv.extents();

    const new_segments = try allocator.alloc(
        bezier_curve.Bezier.Segment,
        crv.segments.len,
    );

    for (crv.segments, new_segments)
        |seg, *dst_seg|
    {
        for (seg.points(), dst_seg.point_ptrs())
            |pt, dst_pt|
        {
            dst_pt.* = _remap(
                pt,
                src_extents[0],
                src_extents[1],
                min_point,
                max_point,
            );
        }
    }

    return .{ .segments = new_segments };
}

test "bezier_math: normalized_to"
{
    var slope2 = [_]bezier_curve.Bezier.Segment{
        .{
            .p0 = control_point.ControlPoint.init(.{ .in = -500, .out = 600 }),
            .p1 = control_point.ControlPoint.init(
                .{ .in = -300, .out = -100 },
            ),
            .p2 = control_point.ControlPoint.init(.{ .in = 200, .out = 300 }),
            .p3 = control_point.ControlPoint.init(.{ .in = 500, .out = 700 }),
        },
    };
    const input_crv: bezier_curve.Bezier = .{ .segments = &slope2 };

    const min_point = control_point.ControlPoint.init(
        .{ .in = -100, .out = -300 },
    );
    const max_point = control_point.ControlPoint.init(
        .{ .in = 100, .out = -200 },
    );

    const result_crv = try normalized_to(
        std.testing.allocator,
        input_crv,
        min_point,
        max_point,
    );
    defer result_crv.deinit(std.testing.allocator);
    const result_extents = result_crv.extents();

    try std.testing.expectEqual(min_point.in, result_extents[0].in);
    try std.testing.expectEqual(min_point.out, result_extents[0].out);

    try std.testing.expectEqual(max_point.in, result_extents[1].in);
    try std.testing.expectEqual(max_point.out, result_extents[1].out);
}

test "bezier_math: normalize_to_screen_coords"
{
    var segments = [_]bezier_curve.Bezier.Segment{
        .{
            .p0 = control_point.ControlPoint.init(.{ .in = -500, .out = 600 }),
            .p1 = control_point.ControlPoint.init(
                .{ .in = -300, .out = -100 },
            ),
            .p2 = control_point.ControlPoint.init(.{ .in = 200, .out = 300 }),
            .p3 = control_point.ControlPoint.init(.{ .in = 500, .out = 700 }),
        },
    };
    const input_crv: bezier_curve.Bezier = .{ .segments = &segments };

    const min_point = control_point.ControlPoint.init(
        .{ .in = 700, .out = 100 },
    );
    const max_point = control_point.ControlPoint.init(
        .{ .in = 2500, .out = 1900 },
    );

    const result_crv = try normalized_to(
        std.testing.allocator,
        input_crv,
        min_point,
        max_point,
    );
    defer result_crv.deinit(std.testing.allocator);
    const result_extents = result_crv.extents();

    try std.testing.expectEqual(min_point.in, result_extents[0].in);
    try std.testing.expectEqual(min_point.out, result_extents[0].out);

    try std.testing.expectEqual(max_point.in, result_extents[1].in);
    try std.testing.expectEqual(max_point.out, result_extents[1].out);
}

// pub fn inverted_bezier(
//     allocator: std.mem.Allocator,
//     crv: bezier_curve.Bezier,
// ) !linear_curve.Linear.Monotonic
// {
//     const lin_crv = try crv.linearized(allocator);
//     defer lin_crv.deinit(allocator);
//
//     return try inverted_linear(allocator, lin_crv);
// }
//
// test "inverted: invert linear"
// {
//     // slope 2
//     const forward_crv = try bezier_curve.Bezier.init_from_start_end(
//         std.testing.allocator,
//             .{.in = -1, .out = -3},
//             .{.in = 1, .out = 1}
//     );
//     defer forward_crv.deinit(std.testing.allocator);
//
//     const inverse_crv = try inverted_bezier(
//         std.testing.allocator,
//         forward_crv
//     );
//     defer inverse_crv.deinit(std.testing.allocator);
//
//     // ensure that temporal ordering is correct
//     {
//         errdefer std.log.err(
//             "knot0.in ({any}) < knot1.in ({any})",
//             .{inverse_crv.knots[0].in, inverse_crv.knots[1].in}
//         );
//         try expect(inverse_crv.knots[0].in < inverse_crv.knots[1].in);
//     }
//
//     var identity_seg = [_]bezier_curve.Bezier.Segment{
//         // slope of 2
//         bezier_curve.Bezier.Segment.init_identity(-3, 1)
//     };
//     const identity_crv:bezier_curve.Bezier = .{ .segments = &identity_seg
// };
//
//     var t :f32 = -1;
//     //           no split at t=1 (end point)
//     while (t<1 - 0.01)
//         : (t += 0.01)
//     {
//         const idntity_p = try identity_crv.output_at_input(t);
//
//         // identity_p(t) == inverse_p(forward_p(t))
//         const forward_p = try forward_crv.output_at_input(t);
//         const inverse_p = try inverse_crv.output_at_input(forward_p);
//
//         errdefer std.log.err(
//             "[t: {any}] ident: {any} forwd: {any} inv: {any}",
//             .{t, idntity_p, forward_p, inverse_p}
//         );
//
//         // A * A-1 => 1
//         try expect_approx_eql(idntity_p, inverse_p);
//     }
// }
// test "invert negative slope linear"
// {
//     // slope 2
//     const forward_crv = try bezier_curve.Bezier.init_from_start_end(
//         std.testing.allocator,
//             .{.in = -1, .out = 1},
//             .{.in = 1, .out = -3}
//     );
//     defer forward_crv.deinit(std.testing.allocator);
//
//     const forward_crv_lin = try forward_crv.linearized(
//         std.testing.allocator
//     );
//     defer forward_crv_lin.deinit(std.testing.allocator);
//
//     const inverse_crv_lin = try inverted_linear(
//         std.testing.allocator,
//         forward_crv_lin
//     );
//     defer inverse_crv_lin.deinit(std.testing.allocator);
//
//     // std.debug.print("\n\n  forward: {any}\n", .{
// forward_crv_lin.extents() });
//     // std.debug.print("\n\n  inverse: {any}\n", .{
// inverse_crv_lin.extents() });
//
//     // ensure that temporal ordering is correct
//     {
//         errdefer std.log.err(
//             "knot0.in ({any}) < knot1.in ({any})",
//             .{inverse_crv_lin.knots[0].in, inverse_crv_lin.knots[1].in}
//         );
//         try expect(inverse_crv_lin.knots[0].in <
// inverse_crv_lin.knots[1].in);
//     }
//
//     const double_inv_lin = try inverted_linear(
//         std.testing.allocator,
//         inverse_crv_lin
//     );
//     defer double_inv_lin.deinit(std.testing.allocator);
//
//     var t: f32 = -1;
//     // end point is exclusive
//     while (t<1 - 0.01)
//         : (t += 0.01)
//     {
//         errdefer std.log.err(
//             "\n  [t: {any}] \n",
//             .{t, }
//         );
//
//         const forward_p = try forward_crv.output_at_input(t);
//         const double__p = try double_inv_lin.output_at_input(t);
//
//         errdefer std.log.err(
//             "[t: {any}] forwd: {any} double_inv: {any}",
//             .{t, forward_p, double__p}
//         );
//
//         try expect_approx_eql(forward_p, double__p);
//
//         // A * A-1 => 1
//         // const inverse_p = try
// inverse_crv_lin.output_at_input(forward_p);
//         // try expect_approx_eql(t, inverse_p);
//     }
// }
// test "BezierMath: invert linear complicated bezier_curve"
// {
//     var segments = [_]bezier_curve.Bezier.Segment{
//         // identity
//         bezier_curve.Bezier.Segment.init_identity(0, 1),
//         // go up
//         bezier_curve.Bezier.Segment.init_from_start_end(
//             .{ .in = 1, .out = 1 },
//             .{ .in = 2, .out = 3 },
//         ),
//         // go down
//         bezier_curve.Bezier.Segment.init_from_start_end(
//             .{ .in = 2, .out = 3 },
//             .{ .in = 3, .out = 1 },
//         ),
//         // identity
//         bezier_curve.Bezier.Segment.init_from_start_end(
//             .{ .in = 3, .out = 1 },
//             .{ .in = 4, .out = 2 },
//         ),
//     };
//     const crv : bezier_curve.Bezier = .{
//         .segments = &segments
//     };
//     const crv_linear = try crv.linearized(
//         std.testing.allocator
//     );
//     defer crv_linear.deinit(std.testing.allocator);
//
//     try bezier_curve.write_json_file_curve(
//         std.testing.allocator,
//         crv_linear,
//         "/var/tmp/forward.linear.json"
//     );
//
//     const crv_linear_inv = try inverted_linear(
//         std.testing.allocator,
//         crv_linear
//     );
//     defer crv_linear_inv.deinit(std.testing.allocator);
//     try bezier_curve.write_json_file_curve(
//         std.testing.allocator,
//         crv_linear_inv,
//         "/var/tmp/inverse.linear.json"
//     );
//
//     const crv_double_inv = try inverted_linear(
//         std.testing.allocator,
//         crv_linear_inv,
//     );
//     defer crv_double_inv.deinit(std.testing.allocator);
//
//     var t:f32 = 0;
//     while (t < 3-0.01)
//         : (t+=0.01)
//     {
//         errdefer std.log.err(
//             "\n  t: {d} err! \n",
//             .{ t, }
//         );
//         const fwd = try crv_linear.output_at_input(t);
//         const dbl = try crv_double_inv.output_at_input(t);
//
//         try std.testing.expectEqual(fwd, dbl);
//
//         // const inv = try crv_linear_inv.output_at_input(fwd);
//         //
//         // errdefer std.log.err(
//         //     "\n  t: {d} not equals projected {d}\n",
//         //     .{ t, inv }
//         // );
//         // try std.testing.expectEqual(t, inv);
//     }
// }

fn _remap(
    t: anytype,
    measure_min: @TypeOf(t),
    measure_max: @TypeOf(t),
    target_min: @TypeOf(t),
    target_max: @TypeOf(t),
) @TypeOf(t)
{
    return opentime.eval(
        (
            // zig fmt: off
            "(((t-measure_min)/(measure_max-measure_min))"
            ++ " * (target_max - target_min)"
            ++ ") + target_min"
            // zig fmt: on
        ),
        .{
            .t = t,
            .measure_min = measure_min,
            .measure_max = measure_max,
            .target_min = target_min,
            .target_max = target_max,
        },
    );
}

fn _rescaled_pt(
    pt: control_point.ControlPoint,
    extents: [2]control_point.ControlPoint,
    target_range: [2]control_point.ControlPoint,
) control_point.ControlPoint
{
    return _remap(
        pt,
        extents[0],
        extents[1],
        target_range[0],
        target_range[1],
    );
}

/// return a new bezier_curve rescaled over the specified target_range
pub fn rescaled_curve(
    allocator: std.mem.Allocator,
    crv: bezier_curve.Bezier,
    target_range: [2]control_point.ControlPoint,
) !bezier_curve.Bezier
{
    const original_extents = crv.extents();

    const new_segments = try allocator.dupe(
        bezier_curve.Bezier.Segment,
        crv.segments,
    );

    for (new_segments)
        |*seg|
    {
        for (seg.point_ptrs())
            |pt|
        {
            pt.* = _rescaled_pt(pt.*, original_extents, target_range);
        }
    }

    return .{
        .segments = new_segments,
    };
}

test "bezier_math: BezierMath: rescaled parameter"
{
    const io = std.testing.io;

    const crv = try bezier_curve.read_curve_json(
        std.testing.allocator,
        io,
        "curves/scurve.curve.json",
    );
    defer std.testing.allocator.free(crv.segments);

    const start_extents = crv.extents();

    try opentime.expect_ordinate_equal(
        opentime.Ordinate.init(-0.5),
        start_extents[0].in,
    );
    try opentime.expect_ordinate_equal(
        opentime.Ordinate.init(0.5),
        start_extents[1].in,
    );

    try opentime.expect_ordinate_equal(
        opentime.Ordinate.init(-0.5),
        start_extents[0].out,
    );
    try opentime.expect_ordinate_equal(
        opentime.Ordinate.init(0.5),
        start_extents[1].out,
    );

    const result = try rescaled_curve(
        std.testing.allocator,
        crv,
        .{
            control_point.ControlPoint.init(.{ .in = 100, .out = 0 }),
            control_point.ControlPoint.init(.{ .in = 200, .out = 10 }),
        },
    );
    defer result.deinit(std.testing.allocator);

    const end_extents = result.extents();

    try opentime.expect_ordinate_equal(100, end_extents[0].in);
    try opentime.expect_ordinate_equal(200, end_extents[1].in);

    try opentime.expect_ordinate_equal(0, end_extents[0].out);
    try opentime.expect_ordinate_equal(10, end_extents[1].out);
}
// TODO: remove this test
// test "inverted: invert bezier"
// {
//     var identity_seg = [_]bezier_curve.Bezier.Segment{
//         bezier_curve.Bezier.Segment.init_identity(-3, 1),
//     };
//     const identity_crv:bezier_curve.Bezier = .{
//         .segments = &identity_seg
//     };
//
//     const a2b_crv = try bezier_curve.read_curve_json(
//         "curves/scurve.curve.json",
//         std.testing.allocator,
//     );
//     defer a2b_crv.deinit(std.testing.allocator);
//     const b2a_lin = try inverted_bezier(
//         std.testing.allocator,
//         a2b_crv,
//     );
//     defer b2a_lin.deinit(std.testing.allocator);
//
//     var t_a :f32 = -0.5;
//     while (t_a<0.5 - generic_curve.EPSILON)
//         : (t_a += 0.01)
//     {
//         errdefer std.log.err(
//             "[t_a: {any}]",
//             .{t_a}
//         );
//         const t_a_computed = try identity_crv.output_at_input(t_a);
//         try expect_approx_eql(t_a, t_a_computed);
//
//         errdefer std.log.err(
//             " ident: {any}",
//             .{t_a_computed}
//         );
//
//         const p_b = try a2b_crv.output_at_input(t_a);
//         errdefer std.log.err(
//             " forwd: {any}",
//             .{p_b}
//         );
//
//         const p_a = try b2a_lin.output_at_input(p_b);
//         errdefer std.log.err(
//             " inv: {any}\n",
//             .{p_a}
//         );
//
//         // A * A-1 => 1
//         try std.testing.expectApproxEqAbs(
//             t_a_computed,
//             p_a,
//             generic_curve.EPSILON * 100,
//         );
//     }
// }
