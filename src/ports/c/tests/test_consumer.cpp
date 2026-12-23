// test_consumer.cpp - C++17 header/umbrella and package-consumer smoke test

#include <wrinkles_c.h>
#include "../opentime/tests/test_harness.h"

TEST(consumer_cpp_umbrella_headers) {
    WrAllocator alloc = wr_allocator_default();
    ContinuousInterval range = continuous_interval_init(
        (ContinuousInterval_InnerType){ .start = 0.0, .end = 5.0 });
    Mapping* e = mapping_empty_create(alloc, range);
    EXPECT_TRUE(e != NULL);
    if (e) {
        ProjectionResult r = mapping_project(e, ordinate_init(1.0));
        EXPECT_TRUE(r.type == PROJECTION_RESULT_GAP);
        mapping_destroy(e, alloc);
    }

    Topology* t = topology_identity_create(alloc, range);
    EXPECT_TRUE(t != NULL);
    if (t) {
        ProjectionResult r = topology_project(t, ordinate_init(2.0));
        EXPECT_TRUE(r.type == PROJECTION_RESULT_SUCCESS_ORDINATE);
        topology_destroy(t, alloc);
    }

    Treecode tc;
    EXPECT_TRUE(treecode_init(&tc, &TREECODE_STD_ALLOCATOR));
    treecode_deinit(&tc, &TREECODE_STD_ALLOCATOR);
}

// The test_harness macros define main via OPENTIME_TEST_MAIN(); this file is
// compiled as C++17 to prove all umbrella headers are C++-compatible.
OPENTIME_TEST_MAIN()
