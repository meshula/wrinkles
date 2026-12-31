//! Conformance tests comparing the C port with Zig curve and time calculations.

// zig_conformance_test.zig
//
// Canonical Zig test fixture linking the authoritative Zig temporal modules
// (opentime/curve/topology) and the C17 Wrinkles C port. It compares
// observable behavior between the two implementations; intentional recorded
// divergences (the Zig MappingAffine inverse bug and C flat-interval inverse
// extension) are tested as explicit C behavior rather than copied into Zig.

const std = @import("std");

const opentime = @import("opentime");
const curve = @import("curve");
const topology = @import("topology");

const c = @import("c_wrinkles");

fn zig_ord(
    v: f64,
) opentime.Ordinate
{
    return opentime.Ordinate.init(v);
}

fn c_ord(
    v: f64,
) c.Ordinate
{
    return c.ordinate_init(v);
}

fn c_interval(
    start: f64,
    end: f64,
) c.ContinuousInterval
{
    return c.continuous_interval_init(.{ .start = start, .end = end });
}

fn c_control_point(
    in_val: f64,
    out_val: f64,
) c.ControlPoint
{
    return c.control_point_init(in_val, out_val);
}

fn expect_close(
    expected: f64,
    actual: f64,
) !void
{
    try std.testing.expect(@abs(expected - actual) <= 1e-9);
}

fn c_result_ord(
    r: c.ProjectionResult,
    out: *c.Ordinate,
) bool
{
    return c.projection_result_ordinate(r, out);
}

fn compare_forward(
    c_topo: *c.Topology,
    z_topo: topology.Topology,
    x: f64,
) !void
{
    const zr = z_topo.project_instantaneous_cc(zig_ord(x));
    const cr = c.topology_project(c_topo, c_ord(x));
    var co: c.Ordinate = undefined;
    if (c_result_ord(cr, &co))
    {
        switch (zr) {
            .success_ordinate => |o| try expect_close(o.v, co.v),
            else => return error.ZigExpectationOrdinateMismatch,
        }
    }
    else if (c.projection_result_is_out_of_bounds(cr))
    {
        try std.testing.expect(zr == .out_of_bounds);
    }
    else
    {
        return error.UnexpectedCProjectionResult;
    }
}

fn compare_inverse_points(
    c_topo: *c.Topology,
    z_topo: topology.Topology,
    y: f64,
    alloc: c.WrAllocator,
) !void
{
    const z_inv = try z_topo.project_instantaneous_cc_inv(
        std.testing.allocator,
        zig_ord(y),
    );
    defer std.testing.allocator.free(z_inv);

    var list: c.ProjectionEntryList = undefined;
    c.projection_entry_list_init(&list);
    defer c.projection_entry_list_free(&list, alloc);

    const status = c.topology_project_inverse(c_topo, c_ord(y), &list, alloc);
    try std.testing.expect(status == c.WR_STATUS_OK);
    try std.testing.expectEqual(z_inv.len, list.count);
    for (list.entries[0..list.count])
        |entry|
    {
        try std.testing.expect(!entry.is_interval);
        var found = false;
        for (z_inv)
            |zo|
        {
            if (@abs(zo.v - entry.ordinate.v) <= 1e-9)
            {
                found = true;
                break;
            }
        }
        try std.testing.expect(found);
    }
}

test "CConformance: compare ordinate, interval and transform primitives"
{
    const a = 2.0;
    const b = 10.0;
    const v = 6.0;
    const z_u = opentime.invlerp(zig_ord(v), zig_ord(a), zig_ord(b));
    const c_u = c.opentime_invlerp(c_ord(v), c_ord(a), c_ord(b));
    try expect_close(z_u.v, c_u.v);

    const z_l = opentime.lerp(z_u, zig_ord(a), zig_ord(b));
    const c_l = c.opentime_lerp(c_u, c_ord(a), c_ord(b));
    try expect_close(z_l.v, c_l.v);

    const z_xf = opentime.AffineTransform1D{
        .offset = zig_ord(2.0),
        .scale = zig_ord(4.0),
    };
    const c_xf = c.AffineTransform1D{
        .offset = c_ord(2.0),
        .scale = c_ord(4.0),
    };
    const z_out = z_xf.applied_to_ordinate(zig_ord(3.0));
    const c_out = c.affine_transform_1d_applied_to_ordinate(c_xf, c_ord(3.0));
    try expect_close(z_out.v, c_out.v);

    const z_inv = z_xf.inverted();
    const c_inv = c.affine_transform_1d_inverted(c_xf);
    const z_back = z_inv.applied_to_ordinate(zig_ord(14.0));
    const c_back = c.affine_transform_1d_applied_to_ordinate(
        c_inv,
        c_ord(14.0),
    );
    try expect_close(z_back.v, c_back.v);
}

test "CConformance: compare affine projection and check the corrected C inverse"
{
    const alloc = c.wr_allocator_default();

    const z_aff = topology.MappingAffine{
        .input_bounds_val = opentime.ContinuousInterval.init(
            .{ .start = 3.0, .end = 6.0 },
        ),
        .input_to_output_xform = .{
            .offset = zig_ord(2.0),
            .scale = zig_ord(4.0),
        },
    };
    var z_topo = try topology.Topology.init_affine(
        std.testing.allocator,
        z_aff,
    );
    defer z_topo.deinit(std.testing.allocator);

    const c_aff = c.topology_affine_create(
        alloc,
        c_interval(3.0, 6.0),
        c.AffineTransform1D{ .offset = c_ord(2.0), .scale = c_ord(4.0) },
    );
    try std.testing.expect(c_aff != null);
    defer c.topology_destroy(c_aff, alloc);

    const samples = [_]f64{ 3.0, 3.5, 4.25, 5.9 };
    for (samples)
        |x|
    {
        try compare_forward(c_aff.?, z_topo, x);
    }

    // C mapping/topology inverse implements the mathematically correct
    // inverse.
    // (Zig MappingAffine.project_instantaneous_cc_inv currently applies the
    // forward transform; recorded as an intentional conformance divergence.)
    var fwd: c.Ordinate = undefined;
    const r = c.topology_project(c_aff.?, c_ord(4.0));
    try std.testing.expect(c_result_ord(r, &fwd));
    try expect_close(18.0, fwd.v);

    var list: c.ProjectionEntryList = undefined;
    c.projection_entry_list_init(&list);
    defer c.projection_entry_list_free(&list, alloc);
    const st = c.topology_project_inverse(c_aff.?, c_ord(14.0), &list, alloc);
    try std.testing.expect(st == c.WR_STATUS_OK);
    try std.testing.expectEqual(@as(usize, 1), list.count);
    try std.testing.expect(!list.entries[0].is_interval);
    try expect_close(3.0, list.entries[0].ordinate.v);
}

test "CConformance: compare forward and inverse projections across a fold"
{
    const alloc = c.wr_allocator_default();
    const z_knots = [_]curve.ControlPoint{
        curve.ControlPoint.init(.{ .in = 0.0, .out = 0.0 }),
        curve.ControlPoint.init(.{ .in = 2.0, .out = 4.0 }),
        curve.ControlPoint.init(.{ .in = 4.0, .out = 0.0 }),
    };
    var z_topo = try topology.Topology.init_linear_knots(
        std.testing.allocator,
        &z_knots,
    );
    defer z_topo.deinit(std.testing.allocator);

    const c_knots = [_]c.ControlPoint{
        c_control_point(0.0, 0.0),
        c_control_point(2.0, 4.0),
        c_control_point(4.0, 0.0),
    };
    const c_topo = c.topology_linear_create(alloc, &c_knots, c_knots.len);
    try std.testing.expect(c_topo != null);
    defer c.topology_destroy(c_topo, alloc);

    const xs = [_]f64{ 0.25, 0.5, 1.0, 1.5, 2.0, 2.5, 3.0, 3.5, 3.9 };
    for (xs)
        |x|
    {
        try compare_forward(c_topo.?, z_topo, x);
    }

    const ys = [_]f64{ 0.5, 1.0, 2.0, 3.0, 3.5 };
    for (ys)
        |y|
    {
        try compare_inverse_points(c_topo.?, z_topo, y, alloc);
    }
}

test "CConformance: compare plateau projection and the non-flat inverse"
{
    const alloc = c.wr_allocator_default();
    const z_knots = [_]curve.ControlPoint{
        curve.ControlPoint.init(.{ .in = 0.0, .out = 0.0 }),
        curve.ControlPoint.init(.{ .in = 2.0, .out = 4.0 }),
        curve.ControlPoint.init(.{ .in = 4.0, .out = 4.0 }),
        curve.ControlPoint.init(.{ .in = 6.0, .out = 0.0 }),
    };
    var z_topo = try topology.Topology.init_linear_knots(
        std.testing.allocator,
        &z_knots,
    );
    defer z_topo.deinit(std.testing.allocator);

    const c_knots = [_]c.ControlPoint{
        c_control_point(0.0, 0.0),
        c_control_point(2.0, 4.0),
        c_control_point(4.0, 4.0),
        c_control_point(6.0, 0.0),
    };
    const c_topo = c.topology_linear_create(alloc, &c_knots, c_knots.len);
    try std.testing.expect(c_topo != null);
    defer c.topology_destroy(c_topo, alloc);

    const xs = [_]f64{ 0.25, 0.5, 1.0, 1.5, 2.0, 3.0, 4.0, 4.5, 5.0, 5.5 };
    for (xs)
        |x|
    {
        try compare_forward(c_topo.?, z_topo, x);
    }

    // Non-flat output preimages agree with Zig.
    const ys = [_]f64{ 0.5, 2.0, 3.5 };
    for (ys)
        |y|
    {
        try compare_inverse_points(c_topo.?, z_topo, y, alloc);
    }

    // C extension: flat plateau preimage is an interval [2,4]; Zig's single
    // ordinate inverse helper currently has no interval form for this case.
    var list: c.ProjectionEntryList = undefined;
    c.projection_entry_list_init(&list);
    defer c.projection_entry_list_free(&list, alloc);
    const status = c.topology_project_inverse(
        c_topo.?,
        c_ord(4.0),
        &list,
        alloc,
    );
    try std.testing.expect(status == c.WR_STATUS_OK);
    try std.testing.expectEqual(@as(usize, 1), list.count);
    try std.testing.expect(list.entries[0].is_interval);
    try expect_close(2.0, list.entries[0].interval.start.v);
    try expect_close(4.0, list.entries[0].interval.end.v);
}

test "CConformance: compare forward and inverse projections of joined topologies"
{
    const alloc = c.wr_allocator_default();

    const z_id_knots = [_]curve.ControlPoint{
        curve.ControlPoint.init(.{ .in = 0.0, .out = 0.0 }),
        curve.ControlPoint.init(.{ .in = 4.0, .out = 4.0 }),
    };
    const z_fold_knots = [_]curve.ControlPoint{
        curve.ControlPoint.init(.{ .in = 0.0, .out = 0.0 }),
        curve.ControlPoint.init(.{ .in = 2.0, .out = 4.0 }),
        curve.ControlPoint.init(.{ .in = 4.0, .out = 0.0 }),
    };
    var z_id = try topology.Topology.init_linear_knots(
        std.testing.allocator,
        &z_id_knots,
    );
    defer z_id.deinit(std.testing.allocator);
    var z_fold = try topology.Topology.init_linear_knots(
        std.testing.allocator,
        &z_fold_knots,
    );
    defer z_fold.deinit(std.testing.allocator);

    var z_join = try topology.join(
        std.testing.allocator,
        .{ .a2b = z_id, .b2c = z_fold },
    );
    defer z_join.deinit(std.testing.allocator);

    const c_id_knots = [_]c.ControlPoint{
        c_control_point(0.0, 0.0),
        c_control_point(4.0, 4.0),
    };
    const c_fold_knots = [_]c.ControlPoint{
        c_control_point(0.0, 0.0),
        c_control_point(2.0, 4.0),
        c_control_point(4.0, 0.0),
    };
    const c_id = c.topology_linear_create(alloc, &c_id_knots, c_id_knots.len);
    const c_fold = c.topology_linear_create(
        alloc,
        &c_fold_knots,
        c_fold_knots.len,
    );
    try std.testing.expect(
        (
            c_id != null
            and c_fold != null
        ),
    );
    defer c.topology_destroy(c_id, alloc);
    defer c.topology_destroy(c_fold, alloc);

    var status: c.WrStatus = c.WR_STATUS_INVALID_ARGUMENT;
    const c_join = c.topology_join(c_id, c_fold, alloc, &status);
    try std.testing.expect(c_join != null);
    try std.testing.expect(status == c.WR_STATUS_OK);
    defer c.topology_destroy(c_join, alloc);

    const xs = [_]f64{ 0.25, 0.5, 1.0, 1.5, 2.0, 2.5, 3.0, 3.5, 3.9 };
    for (xs)
        |x|
    {
        try compare_forward(c_join.?, z_join, x);
    }
    const ys = [_]f64{ 0.5, 1.0, 2.0, 3.0, 3.5 };
    for (ys)
        |y|
    {
        try compare_inverse_points(c_join.?, z_join, y, alloc);
    }
}
