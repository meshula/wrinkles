// test_topology.c - C topology conformance tests

#include "../topology.h"
#include "../../opentime/tests/test_harness.h"
#include <math.h>

static ControlPoint cp(double in, double out) {
    return control_point_init(in, out);
}

static void expect_topology_ordinate(ProjectionResult r, double expected) {
    EXPECT_TRUE(r.type == PROJECTION_RESULT_SUCCESS_ORDINATE);
    if (r.type == PROJECTION_RESULT_SUCCESS_ORDINATE) {
        EXPECT_FLOAT_EQ(expected, r.data.ordinate.v, 1e-9);
    }
}

static void expect_entry_point(const ProjectionEntryList* list, size_t index, double expected) {
    EXPECT_TRUE(list->count > index);
    if (list->count <= index) return;
    const ProjectionEntry* e = &list->entries[index];
    EXPECT_FALSE(e->is_interval);
    if (!e->is_interval) {
        EXPECT_FLOAT_EQ(expected, e->ordinate.v, 1e-9);
    }
}

static void expect_entry_interval(const ProjectionEntryList* list, size_t index,
                                  double start, double end) {
    EXPECT_TRUE(list->count > index);
    if (list->count <= index) return;
    const ProjectionEntry* e = &list->entries[index];
    EXPECT_TRUE(e->is_interval);
    if (e->is_interval) {
        EXPECT_FLOAT_EQ(start, e->interval.start.v, 1e-9);
        EXPECT_FLOAT_EQ(end, e->interval.end.v, 1e-9);
    }
}

TEST(topology_empty_and_identity) {
    WrAllocator alloc = wr_allocator_default();
    Topology* empty = topology_empty_create(alloc);
    EXPECT_TRUE(empty != NULL);
    if (empty) {
        EXPECT_TRUE(topology_mapping_count(empty) == 0);
        ContinuousInterval b;
        EXPECT_FALSE(topology_input_bounds(empty, &b));
        EXPECT_FALSE(topology_output_bounds(empty, &b));
        EXPECT_TRUE(topology_project(empty, ordinate_init(0.0)).type == PROJECTION_RESULT_OUT_OF_BOUNDS);
        ProjectionEntryList list;
        projection_entry_list_init(&list);
        EXPECT_TRUE(topology_project_inverse(empty, ordinate_init(0.0), &list, alloc) == WR_STATUS_OUT_OF_BOUNDS);
        EXPECT_TRUE(list.count == 0);
        projection_entry_list_free(&list, alloc);
        topology_destroy(empty, alloc);
    }

    Topology* id = topology_identity_create(alloc,
        continuous_interval_init((ContinuousInterval_InnerType){ .start = -5.0, .end = 10.0 }));
    EXPECT_TRUE(id != NULL);
    if (id) {
        EXPECT_TRUE(topology_mapping_count(id) == 1);
        ContinuousInterval in_b, out_b;
        EXPECT_TRUE(topology_input_bounds(id, &in_b));
        EXPECT_TRUE(topology_output_bounds(id, &out_b));
        EXPECT_FLOAT_EQ(-5.0, in_b.start.v, 1e-12);
        EXPECT_FLOAT_EQ(10.0, in_b.end.v, 1e-12);
        EXPECT_FLOAT_EQ(-5.0, out_b.start.v, 1e-12);
        EXPECT_FLOAT_EQ(10.0, out_b.end.v, 1e-12);
        expect_topology_ordinate(topology_project(id, ordinate_init(0.0)), 0.0);
        expect_topology_ordinate(topology_project(id, ordinate_init(10.0)), 10.0);
        EXPECT_TRUE(topology_project(id, ordinate_init(-6.0)).type == PROJECTION_RESULT_OUT_OF_BOUNDS);

        ProjectionEntryList list;
        projection_entry_list_init(&list);
        EXPECT_TRUE(topology_project_inverse(id, ordinate_init(3.0), &list, alloc) == WR_STATUS_OK);
        EXPECT_TRUE(list.count == 1);
        expect_entry_point(&list, 0, 3.0);
        projection_entry_list_free(&list, alloc);
        EXPECT_TRUE(topology_project_inverse(id, ordinate_init(11.0), &list, alloc) == WR_STATUS_OUT_OF_BOUNDS);
        topology_destroy(id, alloc);
    }
}

TEST(topology_linear_fold_and_inverse_lists) {
    WrAllocator alloc = wr_allocator_default();
    ControlPoint knots[3] = { cp(0.0, 0.0), cp(2.0, 4.0), cp(4.0, 0.0) };
    Topology* t = topology_linear_create(alloc, knots, 3);
    EXPECT_TRUE(t != NULL);
    if (!t) return;

    EXPECT_TRUE(topology_mapping_count(t) == 2);
    expect_topology_ordinate(topology_project(t, ordinate_init(0.0)), 0.0);
    expect_topology_ordinate(topology_project(t, ordinate_init(1.0)), 2.0);
    expect_topology_ordinate(topology_project(t, ordinate_init(2.0)), 4.0);
    expect_topology_ordinate(topology_project(t, ordinate_init(3.0)), 2.0);
    expect_topology_ordinate(topology_project(t, ordinate_init(4.0)), 0.0);
    EXPECT_TRUE(topology_project(t, ordinate_init(5.0)).type == PROJECTION_RESULT_OUT_OF_BOUNDS);

    ProjectionEntryList list;
    projection_entry_list_init(&list);
    EXPECT_TRUE(topology_project_inverse(t, ordinate_init(2.0), &list, alloc) == WR_STATUS_OK);
    EXPECT_TRUE(list.count == 2);
    expect_entry_point(&list, 0, 1.0);
    expect_entry_point(&list, 1, 3.0);
    projection_entry_list_free(&list, alloc);

    projection_entry_list_init(&list);
    EXPECT_TRUE(topology_project_inverse(t, ordinate_init(4.0), &list, alloc) == WR_STATUS_OK);
    EXPECT_TRUE(list.count == 1);
    expect_entry_point(&list, 0, 2.0);
    projection_entry_list_free(&list, alloc);

    projection_entry_list_init(&list);
    EXPECT_TRUE(topology_project_inverse(t, ordinate_init(0.0), &list, alloc) == WR_STATUS_OK);
    EXPECT_TRUE(list.count == 2);
    expect_entry_point(&list, 0, 0.0);
    expect_entry_point(&list, 1, 4.0);
    projection_entry_list_free(&list, alloc);

    projection_entry_list_init(&list);
    EXPECT_TRUE(topology_project_inverse(t, ordinate_init(5.0), &list, alloc) == WR_STATUS_OUT_OF_BOUNDS);
    projection_entry_list_free(&list, alloc);

    topology_destroy(t, alloc);
}

TEST(topology_linear_plateau_and_critical_splits) {
    WrAllocator alloc = wr_allocator_default();
    ControlPoint knots[4] = { cp(0.0, 0.0), cp(2.0, 4.0), cp(4.0, 4.0), cp(6.0, 0.0) };
    Topology* t = topology_linear_create(alloc, knots, 4);
    EXPECT_TRUE(t != NULL);
    if (!t) return;

    EXPECT_TRUE(topology_mapping_count(t) == 2);
    expect_topology_ordinate(topology_project(t, ordinate_init(1.0)), 2.0);
    expect_topology_ordinate(topology_project(t, ordinate_init(3.0)), 4.0);
    expect_topology_ordinate(topology_project(t, ordinate_init(5.0)), 2.0);

    ProjectionEntryList list;
    projection_entry_list_init(&list);
    EXPECT_TRUE(topology_project_inverse(t, ordinate_init(4.0), &list, alloc) == WR_STATUS_OK);
    EXPECT_TRUE(list.count == 1);
    expect_entry_interval(&list, 0, 2.0, 4.0);
    projection_entry_list_free(&list, alloc);

    projection_entry_list_init(&list);
    EXPECT_TRUE(topology_project_inverse(t, ordinate_init(2.0), &list, alloc) == WR_STATUS_OK);
    EXPECT_TRUE(list.count == 2);
    expect_entry_point(&list, 0, 1.0);
    expect_entry_point(&list, 1, 5.0);
    projection_entry_list_free(&list, alloc);

    topology_destroy(t, alloc);
}

TEST(topology_gaps_and_multiple_mappings) {
    WrAllocator alloc = wr_allocator_default();
    Topology* t = topology_empty_create(alloc);
    EXPECT_TRUE(t != NULL);
    if (!t) return;

    Mapping* first = mapping_affine_create(alloc,
        continuous_interval_init((ContinuousInterval_InnerType){ .start = 0.0, .end = 5.0 }),
        AFFINE_TRANSFORM_1D_IDENTITY);
    Mapping* second = mapping_affine_create(alloc,
        continuous_interval_init((ContinuousInterval_InnerType){ .start = 7.0, .end = 10.0 }),
        AFFINE_TRANSFORM_1D_IDENTITY);
    EXPECT_TRUE(topology_add_mapping(t, first, alloc));
    EXPECT_TRUE(topology_add_mapping(t, second, alloc));
    mapping_destroy(first, alloc);
    mapping_destroy(second, alloc);

    EXPECT_TRUE(topology_mapping_count(t) == 2);
    ContinuousInterval in_b;
    EXPECT_TRUE(topology_input_bounds(t, &in_b));
    EXPECT_FLOAT_EQ(0.0, in_b.start.v, 1e-12);
    EXPECT_FLOAT_EQ(10.0, in_b.end.v, 1e-12);

    expect_topology_ordinate(topology_project(t, ordinate_init(2.0)), 2.0);
    EXPECT_TRUE(topology_project(t, ordinate_init(6.0)).type == PROJECTION_RESULT_GAP);
    expect_topology_ordinate(topology_project(t, ordinate_init(8.0)), 8.0);
    EXPECT_TRUE(topology_project(t, ordinate_init(11.0)).type == PROJECTION_RESULT_OUT_OF_BOUNDS);

    ProjectionEntryList list;
    projection_entry_list_init(&list);
    EXPECT_TRUE(topology_project_inverse(t, ordinate_init(6.0), &list, alloc) == WR_STATUS_GAP);
    EXPECT_TRUE(list.count == 0);
    projection_entry_list_free(&list, alloc);

    projection_entry_list_init(&list);
    EXPECT_TRUE(topology_project_inverse(t, ordinate_init(2.0), &list, alloc) == WR_STATUS_OK);
    EXPECT_TRUE(list.count == 1);
    expect_entry_point(&list, 0, 2.0);
    projection_entry_list_free(&list, alloc);

    topology_destroy(t, alloc);
}

TEST(topology_join_identity_fold_and_gaps) {
    WrAllocator alloc = wr_allocator_default();
    WrStatus st = WR_STATUS_INVALID_ARGUMENT;

    ControlPoint fold_knots[3] = { cp(0.0, 0.0), cp(2.0, 4.0), cp(4.0, 0.0) };
    Topology* fold = topology_linear_create(alloc, fold_knots, 3);
    Topology* id = topology_identity_create(alloc,
        continuous_interval_init((ContinuousInterval_InnerType){ .start = 0.0, .end = 4.0 }));
    Topology* joined = topology_join(fold, id, alloc, &st);
    EXPECT_TRUE(joined != NULL && st == WR_STATUS_OK);
    if (joined) {
        expect_topology_ordinate(topology_project(joined, ordinate_init(1.0)), 2.0);
        expect_topology_ordinate(topology_project(joined, ordinate_init(3.0)), 2.0);
        ProjectionEntryList list;
        projection_entry_list_init(&list);
        EXPECT_TRUE(topology_project_inverse(joined, ordinate_init(2.0), &list, alloc) == WR_STATUS_OK);
        EXPECT_TRUE(list.count == 2);
        expect_entry_point(&list, 0, 1.0);
        expect_entry_point(&list, 1, 3.0);
        projection_entry_list_free(&list, alloc);
        topology_destroy(joined, alloc);
    }

    // Disjoint join yields an empty topology.
    Topology* far = topology_identity_create(alloc,
        continuous_interval_init((ContinuousInterval_InnerType){ .start = 10.0, .end = 12.0 }));
    Topology* disjoint = topology_join(id, far, alloc, &st);
    EXPECT_TRUE(disjoint != NULL && st == WR_STATUS_OK);
    if (disjoint) {
        EXPECT_TRUE(topology_mapping_count(disjoint) == 0);
        topology_destroy(disjoint, alloc);
    }

    // Gap topology composed with identity preserves gaps.
    Topology* gap = topology_empty_create(alloc);
    Mapping* m1 = mapping_affine_create(alloc,
        continuous_interval_init((ContinuousInterval_InnerType){ .start = 0.0, .end = 5.0 }),
        AFFINE_TRANSFORM_1D_IDENTITY);
    Mapping* m2 = mapping_affine_create(alloc,
        continuous_interval_init((ContinuousInterval_InnerType){ .start = 7.0, .end = 10.0 }),
        AFFINE_TRANSFORM_1D_IDENTITY);
    topology_add_mapping(gap, m1, alloc);
    topology_add_mapping(gap, m2, alloc);
    mapping_destroy(m1, alloc);
    mapping_destroy(m2, alloc);
    Topology* wide_id = topology_identity_create(alloc,
        continuous_interval_init((ContinuousInterval_InnerType){ .start = 0.0, .end = 10.0 }));
    Topology* gap_join = topology_join(gap, wide_id, alloc, &st);
    EXPECT_TRUE(gap_join != NULL && st == WR_STATUS_OK);
    if (gap_join) {
        expect_topology_ordinate(topology_project(gap_join, ordinate_init(2.0)), 2.0);
        EXPECT_TRUE(topology_project(gap_join, ordinate_init(6.0)).type == PROJECTION_RESULT_GAP);
        expect_topology_ordinate(topology_project(gap_join, ordinate_init(8.0)), 8.0);
        topology_destroy(gap_join, alloc);
    }

    topology_destroy(gap, alloc);
    topology_destroy(wide_id, alloc);
    topology_destroy(far, alloc);
    topology_destroy(id, alloc);
    topology_destroy(fold, alloc);
}

TEST(topology_clone_validation_and_empty_knots) {
    WrAllocator alloc = wr_allocator_default();
    Topology* empty_knots = topology_linear_create(alloc, NULL, 0);
    EXPECT_TRUE(empty_knots != NULL);
    if (empty_knots) {
        EXPECT_TRUE(topology_mapping_count(empty_knots) == 0);
        topology_destroy(empty_knots, alloc);
    }

    ControlPoint bad_input[2] = { cp(1.0, 0.0), cp(1.0, 1.0) };
    EXPECT_TRUE(topology_linear_create(alloc, bad_input, 2) == NULL);
    ControlPoint valid[2] = { cp(0.0, 0.0), cp(2.0, 4.0) };
    Topology* t = topology_linear_create(alloc, valid, 2);
    EXPECT_TRUE(t != NULL);
    if (t) {
        Topology* c = topology_clone(t, alloc);
        EXPECT_TRUE(c != NULL);
        if (c) {
            expect_topology_ordinate(topology_project(c, ordinate_init(1.0)), 2.0);
            topology_destroy(c, alloc);
        }
        topology_destroy(t, alloc);
    }
}

OPENTIME_TEST_MAIN()
