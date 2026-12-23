// test_mapping.c - C mapping primitives conformance tests

#include "../mapping.h"
#include "../topology.h"
#include "../../opentime/tests/test_harness.h"
#include <math.h>

static ControlPoint cp(double in, double out) {
    return control_point_init(in, out);
}

static void expect_success_ordinate(ProjectionResult r, double expected) {
    EXPECT_TRUE(r.type == PROJECTION_RESULT_SUCCESS_ORDINATE);
    if (r.type == PROJECTION_RESULT_SUCCESS_ORDINATE) {
        EXPECT_FLOAT_EQ(expected, r.data.ordinate.v, 1e-9);
    }
}

static void expect_success_interval(ProjectionResult r, double start, double end) {
    EXPECT_TRUE(r.type == PROJECTION_RESULT_SUCCESS_INTERVAL);
    if (r.type == PROJECTION_RESULT_SUCCESS_INTERVAL) {
        EXPECT_FLOAT_EQ(start, r.data.interval.start.v, 1e-9);
        EXPECT_FLOAT_EQ(end, r.data.interval.end.v, 1e-9);
    }
}

TEST(mapping_affine_identity_and_bounds) {
    WrAllocator alloc = wr_allocator_default();
    ContinuousInterval bounds = continuous_interval_init(
        (ContinuousInterval_InnerType){ .start = -10.0, .end = 10.0 });
    Mapping* m = mapping_affine_create(alloc, bounds, AFFINE_TRANSFORM_1D_IDENTITY);
    EXPECT_TRUE(m != NULL);
    if (!m) return;

    EXPECT_TRUE(mapping_kind(m) == WR_MAPPING_AFFINE);
    ContinuousInterval in_b, out_b;
    EXPECT_TRUE(mapping_input_bounds(m, &in_b));
    EXPECT_TRUE(mapping_output_bounds(m, &out_b));
    EXPECT_FLOAT_EQ(-10.0, in_b.start.v, 1e-12);
    EXPECT_FLOAT_EQ(10.0, in_b.end.v, 1e-12);
    EXPECT_FLOAT_EQ(-10.0, out_b.start.v, 1e-12);
    EXPECT_FLOAT_EQ(10.0, out_b.end.v, 1e-12);

    expect_success_ordinate(mapping_project(m, ordinate_init(0.0)), 0.0);
    expect_success_ordinate(mapping_project(m, ordinate_init(10.0)), 10.0);
    expect_success_ordinate(mapping_project(m, ordinate_init(-10.0)), -10.0);
    EXPECT_TRUE(mapping_project(m, ordinate_init(12.0)).type == PROJECTION_RESULT_OUT_OF_BOUNDS);
    EXPECT_TRUE(mapping_project_inverse(m, ordinate_init(12.0)).type == PROJECTION_RESULT_OUT_OF_BOUNDS);
    expect_success_ordinate(mapping_project_inverse(m, ordinate_init(4.0)), 4.0);

    mapping_destroy(m, alloc);
}

TEST(mapping_affine_non_identity_and_inverse) {
    WrAllocator alloc = wr_allocator_default();
    ContinuousInterval bounds = continuous_interval_init(
        (ContinuousInterval_InnerType){ .start = 3.0, .end = 6.0 });
    AffineTransform1D xf = { .offset = ordinate_init(2.0), .scale = ordinate_init(4.0) };
    Mapping* m = mapping_affine_create(alloc, bounds, xf);
    EXPECT_TRUE(m != NULL);
    if (!m) return;

    expect_success_ordinate(mapping_project(m, ordinate_init(3.0)), 14.0);
    expect_success_ordinate(mapping_project(m, ordinate_init(6.0)), 26.0);
    // Corrected inverse semantics: x = (y - offset) / scale.
    expect_success_ordinate(mapping_project_inverse(m, ordinate_init(14.0)), 3.0);
    expect_success_ordinate(mapping_project_inverse(m, ordinate_init(26.0)), 6.0);
    expect_success_ordinate(mapping_project_inverse(m, ordinate_init(16.0)), 3.5);
    EXPECT_TRUE(mapping_project_inverse(m, ordinate_init(13.0)).type == PROJECTION_RESULT_OUT_OF_BOUNDS);
    EXPECT_TRUE(mapping_project_inverse(m, ordinate_init(27.0)).type == PROJECTION_RESULT_OUT_OF_BOUNDS);

    mapping_destroy(m, alloc);
}

TEST(mapping_affine_negative_scale) {
    WrAllocator alloc = wr_allocator_default();
    ContinuousInterval bounds = continuous_interval_init(
        (ContinuousInterval_InnerType){ .start = 0.0, .end = 10.0 });
    AffineTransform1D xf = { .offset = ordinate_init(20.0), .scale = ordinate_init(-2.0) };
    Mapping* m = mapping_affine_create(alloc, bounds, xf);
    EXPECT_TRUE(m != NULL);
    if (!m) return;

    ContinuousInterval out_b;
    EXPECT_TRUE(mapping_output_bounds(m, &out_b));
    EXPECT_FLOAT_EQ(0.0, out_b.start.v, 1e-12);
    EXPECT_FLOAT_EQ(20.0, out_b.end.v, 1e-12);
    expect_success_ordinate(mapping_project(m, ordinate_init(0.0)), 20.0);
    expect_success_ordinate(mapping_project(m, ordinate_init(10.0)), 0.0);
    expect_success_ordinate(mapping_project_inverse(m, ordinate_init(20.0)), 0.0);
    expect_success_ordinate(mapping_project_inverse(m, ordinate_init(0.0)), 10.0);
    expect_success_ordinate(mapping_project_inverse(m, ordinate_init(10.0)), 5.0);
    EXPECT_TRUE(mapping_project_inverse(m, ordinate_init(21.0)).type == PROJECTION_RESULT_OUT_OF_BOUNDS);

    mapping_destroy(m, alloc);
}

TEST(mapping_affine_zero_scale_is_flat_range) {
    WrAllocator alloc = wr_allocator_default();
    ContinuousInterval bounds = continuous_interval_init(
        (ContinuousInterval_InnerType){ .start = 0.0, .end = 10.0 });
    AffineTransform1D xf = { .offset = ordinate_init(5.0), .scale = ordinate_init(0.0) };
    Mapping* m = mapping_affine_create(alloc, bounds, xf);
    EXPECT_TRUE(m != NULL);
    if (!m) return;

    expect_success_ordinate(mapping_project(m, ordinate_init(3.0)), 5.0);
    expect_success_interval(mapping_project_inverse(m, ordinate_init(5.0)), 0.0, 10.0);
    EXPECT_TRUE(mapping_project_inverse(m, ordinate_init(6.0)).type == PROJECTION_RESULT_OUT_OF_BOUNDS);

    mapping_destroy(m, alloc);
}

TEST(mapping_empty_gap_and_out_of_bounds) {
    WrAllocator alloc = wr_allocator_default();
    ContinuousInterval range = continuous_interval_init(
        (ContinuousInterval_InnerType){ .start = 0.0, .end = 10.0 });
    Mapping* m = mapping_empty_create(alloc, range);
    EXPECT_TRUE(m != NULL);
    if (!m) return;

    EXPECT_TRUE(mapping_kind(m) == WR_MAPPING_EMPTY);
    EXPECT_TRUE(mapping_project(m, ordinate_init(3.0)).type == PROJECTION_RESULT_GAP);
    EXPECT_TRUE(mapping_project(m, ordinate_init(11.0)).type == PROJECTION_RESULT_OUT_OF_BOUNDS);
    EXPECT_TRUE(mapping_project_inverse(m, ordinate_init(3.0)).type == PROJECTION_RESULT_GAP);
    EXPECT_TRUE(mapping_project_inverse(m, ordinate_init(11.0)).type == PROJECTION_RESULT_OUT_OF_BOUNDS);

    mapping_destroy(m, alloc);
}

TEST(mapping_linear_rising_and_inverse) {
    WrAllocator alloc = wr_allocator_default();
    ControlPoint knots[2] = { cp(0.0, 0.0), cp(10.0, 20.0) };
    Mapping* m = mapping_linear_create(alloc, knots, 2);
    EXPECT_TRUE(m != NULL);
    if (!m) return;

    EXPECT_TRUE(mapping_kind(m) == WR_MAPPING_LINEAR);
    ContinuousInterval in_b, out_b;
    EXPECT_TRUE(mapping_input_bounds(m, &in_b));
    EXPECT_TRUE(mapping_output_bounds(m, &out_b));
    EXPECT_FLOAT_EQ(0.0, in_b.start.v, 1e-12);
    EXPECT_FLOAT_EQ(10.0, in_b.end.v, 1e-12);
    EXPECT_FLOAT_EQ(0.0, out_b.start.v, 1e-12);
    EXPECT_FLOAT_EQ(20.0, out_b.end.v, 1e-12);

    expect_success_ordinate(mapping_project(m, ordinate_init(5.0)), 10.0);
    expect_success_ordinate(mapping_project(m, ordinate_init(0.0)), 0.0);
    expect_success_ordinate(mapping_project(m, ordinate_init(10.0)), 20.0);
    EXPECT_TRUE(mapping_project(m, ordinate_init(-1.0)).type == PROJECTION_RESULT_OUT_OF_BOUNDS);
    EXPECT_TRUE(mapping_project(m, ordinate_init(11.0)).type == PROJECTION_RESULT_OUT_OF_BOUNDS);

    expect_success_ordinate(mapping_project_inverse(m, ordinate_init(10.0)), 5.0);
    expect_success_ordinate(mapping_project_inverse(m, ordinate_init(0.0)), 0.0);
    expect_success_ordinate(mapping_project_inverse(m, ordinate_init(20.0)), 10.0);
    EXPECT_TRUE(mapping_project_inverse(m, ordinate_init(21.0)).type == PROJECTION_RESULT_OUT_OF_BOUNDS);

    mapping_destroy(m, alloc);
}

TEST(mapping_linear_falling_and_flat_plateau) {
    WrAllocator alloc = wr_allocator_default();
    ControlPoint falling[2] = { cp(0.0, 20.0), cp(10.0, 0.0) };
    Mapping* f = mapping_linear_create(alloc, falling, 2);
    EXPECT_TRUE(f != NULL);
    if (f) {
        expect_success_ordinate(mapping_project(f, ordinate_init(5.0)), 10.0);
        expect_success_ordinate(mapping_project_inverse(f, ordinate_init(10.0)), 5.0);
        expect_success_ordinate(mapping_project_inverse(f, ordinate_init(20.0)), 0.0);
        expect_success_ordinate(mapping_project_inverse(f, ordinate_init(0.0)), 10.0);
        mapping_destroy(f, alloc);
    }

    ControlPoint plateau[4] = {
        cp(0.0, 0.0), cp(2.0, 5.0), cp(5.0, 5.0), cp(8.0, 10.0)
    };
    Mapping* p = mapping_linear_create(alloc, plateau, 4);
    EXPECT_TRUE(p != NULL);
    if (p) {
        expect_success_ordinate(mapping_project(p, ordinate_init(1.0)), 2.5);
        expect_success_ordinate(mapping_project(p, ordinate_init(3.0)), 5.0);
        expect_success_ordinate(mapping_project(p, ordinate_init(6.5)), 7.5);
        expect_success_interval(mapping_project_inverse(p, ordinate_init(5.0)), 2.0, 5.0);
        expect_success_ordinate(mapping_project_inverse(p, ordinate_init(2.5)), 1.0);
        expect_success_ordinate(mapping_project_inverse(p, ordinate_init(7.5)), 6.5);
        mapping_destroy(p, alloc);
    }

    ControlPoint fully_flat[2] = { cp(0.0, 5.0), cp(4.0, 5.0) };
    Mapping* ff = mapping_linear_create(alloc, fully_flat, 2);
    EXPECT_TRUE(ff != NULL);
    if (ff) {
        expect_success_ordinate(mapping_project(ff, ordinate_init(2.0)), 5.0);
        expect_success_interval(mapping_project_inverse(ff, ordinate_init(5.0)), 0.0, 4.0);
        mapping_destroy(ff, alloc);
    }
}

TEST(mapping_linear_single_knot_and_invalid_inputs) {
    WrAllocator alloc = wr_allocator_default();
    ControlPoint one[1] = { cp(3.0, 7.0) };
    Mapping* m = mapping_linear_create(alloc, one, 1);
    EXPECT_TRUE(m != NULL);
    if (m) {
        expect_success_ordinate(mapping_project(m, ordinate_init(3.0)), 7.0);
        EXPECT_TRUE(mapping_project(m, ordinate_init(2.0)).type == PROJECTION_RESULT_OUT_OF_BOUNDS);
        expect_success_ordinate(mapping_project_inverse(m, ordinate_init(7.0)), 3.0);
        mapping_destroy(m, alloc);
    }

    ControlPoint bad_in[2] = { cp(5.0, 0.0), cp(5.0, 1.0) };
    EXPECT_TRUE(mapping_linear_create(alloc, bad_in, 2) == NULL);
    ControlPoint bad_mono[3] = { cp(0.0, 0.0), cp(1.0, 2.0), cp(2.0, 1.0) };
    EXPECT_TRUE(mapping_linear_create(alloc, bad_mono, 3) == NULL);
    ControlPoint nan_knot[2] = { cp(0.0, 0.0), cp(1.0, (double)NAN) };
    EXPECT_TRUE(mapping_linear_create(alloc, nan_knot, 2) == NULL);
    EXPECT_TRUE(mapping_linear_create(alloc, NULL, 0) == NULL);
}

TEST(mapping_join_affine_affine_and_empty) {
    WrAllocator alloc = wr_allocator_default();
    Mapping* a = mapping_affine_create(alloc,
        continuous_interval_init((ContinuousInterval_InnerType){ .start = 0.0, .end = 10.0 }),
        (AffineTransform1D){ .offset = ordinate_init(0.0), .scale = ordinate_init(2.0) });
    Mapping* b = mapping_affine_create(alloc,
        continuous_interval_init((ContinuousInterval_InnerType){ .start = 5.0, .end = 15.0 }),
        (AffineTransform1D){ .offset = ordinate_init(1.0), .scale = ordinate_init(3.0) });
    WrStatus st = WR_STATUS_INVALID_ARGUMENT;
    Mapping* j = mapping_join(a, b, alloc, &st);
    EXPECT_TRUE(j != NULL);
    EXPECT_TRUE(st == WR_STATUS_OK);
    if (j) {
        EXPECT_TRUE(mapping_kind(j) == WR_MAPPING_AFFINE);
        ContinuousInterval in_b, out_b;
        EXPECT_TRUE(mapping_input_bounds(j, &in_b));
        EXPECT_TRUE(mapping_output_bounds(j, &out_b));
        EXPECT_FLOAT_EQ(2.5, in_b.start.v, 1e-9);
        EXPECT_FLOAT_EQ(7.5, in_b.end.v, 1e-9);
        EXPECT_FLOAT_EQ(16.0, out_b.start.v, 1e-9);
        EXPECT_FLOAT_EQ(46.0, out_b.end.v, 1e-9);
        expect_success_ordinate(mapping_project(j, ordinate_init(2.5)), 16.0);
        expect_success_ordinate(mapping_project(j, ordinate_init(7.5)), 46.0);
        mapping_destroy(j, alloc);
    }

    Mapping* disjoint = mapping_affine_create(alloc,
        continuous_interval_init((ContinuousInterval_InnerType){ .start = 30.0, .end = 40.0 }),
        AFFINE_TRANSFORM_1D_IDENTITY);
    Mapping* e = mapping_join(a, disjoint, alloc, &st);
    EXPECT_TRUE(e != NULL);
    EXPECT_TRUE(st == WR_STATUS_OK);
    if (e) {
        EXPECT_TRUE(mapping_kind(e) == WR_MAPPING_EMPTY);
        ContinuousInterval in_b;
        EXPECT_TRUE(mapping_input_bounds(e, &in_b));
        EXPECT_FLOAT_EQ(0.0, in_b.start.v, 1e-12);
        EXPECT_FLOAT_EQ(10.0, in_b.end.v, 1e-12);
        mapping_destroy(e, alloc);
    }
    mapping_destroy(disjoint, alloc);

    Mapping* empty = mapping_empty_create(alloc,
        continuous_interval_init((ContinuousInterval_InnerType){ .start = 0.0, .end = 5.0 }));
    Mapping* je = mapping_join(empty, b, alloc, &st);
    EXPECT_TRUE(je != NULL && mapping_kind(je) == WR_MAPPING_EMPTY);
    if (je) mapping_destroy(je, alloc);
    mapping_destroy(empty, alloc);
    mapping_destroy(a, alloc);
    mapping_destroy(b, alloc);
}

TEST(mapping_join_affine_linear_and_linear_affine) {
    WrAllocator alloc = wr_allocator_default();
    Mapping* aff = mapping_affine_create(alloc,
        continuous_interval_init((ContinuousInterval_InnerType){ .start = 0.0, .end = 10.0 }),
        (AffineTransform1D){ .offset = ordinate_init(0.0), .scale = ordinate_init(2.0) });
    ControlPoint lin_knots[3] = { cp(0.0, 0.0), cp(10.0, 10.0), cp(20.0, 30.0) };
    Mapping* lin = mapping_linear_create(alloc, lin_knots, 3);
    WrStatus st = WR_STATUS_INVALID_ARGUMENT;

    Mapping* j1 = mapping_join(aff, lin, alloc, &st);
    EXPECT_TRUE(j1 != NULL && st == WR_STATUS_OK);
    if (j1) {
        EXPECT_TRUE(mapping_kind(j1) == WR_MAPPING_LINEAR);
        expect_success_ordinate(mapping_project(j1, ordinate_init(2.5)), 5.0);
        expect_success_ordinate(mapping_project(j1, ordinate_init(5.0)), 10.0);
        expect_success_ordinate(mapping_project(j1, ordinate_init(7.5)), 20.0);
        mapping_destroy(j1, alloc);
    }

    Mapping* lin_a = mapping_linear_create(alloc, (ControlPoint[]){ cp(0.0, 0.0), cp(10.0, 20.0) }, 2);
    Mapping* aff_b = mapping_affine_create(alloc,
        continuous_interval_init((ContinuousInterval_InnerType){ .start = 0.0, .end = 20.0 }),
        (AffineTransform1D){ .offset = ordinate_init(1.0), .scale = ordinate_init(2.0) });
    Mapping* j2 = mapping_join(lin_a, aff_b, alloc, &st);
    EXPECT_TRUE(j2 != NULL && st == WR_STATUS_OK);
    if (j2) {
        EXPECT_TRUE(mapping_kind(j2) == WR_MAPPING_LINEAR);
        expect_success_ordinate(mapping_project(j2, ordinate_init(0.0)), 1.0);
        expect_success_ordinate(mapping_project(j2, ordinate_init(5.0)), 21.0);
        expect_success_ordinate(mapping_project(j2, ordinate_init(10.0)), 41.0);
        mapping_destroy(j2, alloc);
    }

    mapping_destroy(lin_a, alloc);
    mapping_destroy(aff_b, alloc);
    mapping_destroy(aff, alloc);
    mapping_destroy(lin, alloc);
}

TEST(mapping_join_linear_linear_and_flat_plateau) {
    WrAllocator alloc = wr_allocator_default();
    Mapping* a = mapping_linear_create(alloc,
        (ControlPoint[]){ cp(0.0, 0.0), cp(10.0, 10.0) }, 2);
    Mapping* b = mapping_linear_create(alloc,
        (ControlPoint[]){ cp(0.0, 0.0), cp(5.0, 25.0), cp(10.0, 50.0) }, 3);
    WrStatus st = WR_STATUS_INVALID_ARGUMENT;
    Mapping* j = mapping_join(a, b, alloc, &st);
    EXPECT_TRUE(j != NULL && st == WR_STATUS_OK);
    if (j) {
        EXPECT_TRUE(mapping_kind(j) == WR_MAPPING_LINEAR);
        expect_success_ordinate(mapping_project(j, ordinate_init(2.5)), 12.5);
        expect_success_ordinate(mapping_project(j, ordinate_init(5.0)), 25.0);
        expect_success_ordinate(mapping_project(j, ordinate_init(7.5)), 37.5);
        mapping_destroy(j, alloc);
    }

    Mapping* plateau = mapping_linear_create(alloc,
        (ControlPoint[]){ cp(0.0, 0.0), cp(2.0, 5.0), cp(5.0, 5.0), cp(8.0, 10.0) }, 4);
    Mapping* scale = mapping_affine_create(alloc,
        continuous_interval_init((ContinuousInterval_InnerType){ .start = 0.0, .end = 10.0 }),
        (AffineTransform1D){ .offset = ordinate_init(0.0), .scale = ordinate_init(2.0) });
    Mapping* jf = mapping_join(plateau, scale, alloc, &st);
    EXPECT_TRUE(jf != NULL && st == WR_STATUS_OK);
    if (jf) {
        expect_success_ordinate(mapping_project(jf, ordinate_init(3.0)), 10.0);
        expect_success_interval(mapping_project_inverse(jf, ordinate_init(10.0)), 2.0, 5.0);
        mapping_destroy(jf, alloc);
    }
    mapping_destroy(plateau, alloc);
    mapping_destroy(scale, alloc);
    mapping_destroy(a, alloc);
    mapping_destroy(b, alloc);
}

OPENTIME_TEST_MAIN()
