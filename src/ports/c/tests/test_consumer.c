// test_consumer.c - C17 header/umbrella and package-consumer smoke test

#include <wrinkles_c.h>
#include "../opentime/tests/test_harness.h"

TEST(consumer_c_umbrella_headers) {
    WrAllocator alloc = wr_allocator_default();
    ControlPoint knots[2] = {
        control_point_init(0.0, 0.0),
        control_point_init(10.0, 20.0)
    };
    Mapping* m = mapping_linear_create(alloc, knots, 2);
    EXPECT_TRUE(m != NULL);
    if (m) {
        ProjectionResult r = mapping_project(m, ordinate_init(5.0));
        EXPECT_TRUE(r.type == PROJECTION_RESULT_SUCCESS_ORDINATE);
        if (r.type == PROJECTION_RESULT_SUCCESS_ORDINATE) {
            EXPECT_FLOAT_EQ(10.0, r.data.ordinate.v, 1e-9);
        }
        mapping_destroy(m, alloc);
    }

    Topology* t = topology_linear_create(alloc, knots, 2);
    EXPECT_TRUE(t != NULL);
    if (t) {
        ProjectionResult r = topology_project(t, ordinate_init(5.0));
        EXPECT_TRUE(r.type == PROJECTION_RESULT_SUCCESS_ORDINATE);
        topology_destroy(t, alloc);
    }
}

OPENTIME_TEST_MAIN()
