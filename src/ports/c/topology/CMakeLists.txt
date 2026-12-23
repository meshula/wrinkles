cmake_minimum_required(VERSION 3.17)

project(topology_c
    VERSION 0.1.0
    LANGUAGES C
    DESCRIPTION "Topology library - monotonic mappings and composed temporal topologies (C port)"
)

set(CMAKE_C_STANDARD 17)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_C_EXTENSIONS OFF)

if(CMAKE_C_COMPILER_ID MATCHES "GNU|Clang")
    add_compile_options(
        -Wall -Wextra -Wpedantic -Werror
        -Wformat=2 -Wconversion -Wsign-conversion
        -Wdouble-promotion -Wcast-qual -Wcast-align
        -Wmissing-include-dirs -Wundef -Wshadow
    )
elseif(CMAKE_C_COMPILER_ID MATCHES "MSVC")
    add_compile_options(/W4 /WX)
endif()

add_library(topology STATIC
    mapping.c
    topology.c
)

target_include_directories(topology PUBLIC
    $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/..>
    $<INSTALL_INTERFACE:include>
)
target_link_libraries(topology PUBLIC curve opentime)
if(UNIX)
    target_link_libraries(topology PUBLIC m)
endif()

include(CTest)
if(BUILD_TESTING)
    set(_opentime_test_harness_dir "${CMAKE_CURRENT_SOURCE_DIR}/../opentime/tests")

    add_executable(test_mapping tests/test_mapping.c)
    target_link_libraries(test_mapping PRIVATE topology opentime curve)
    target_include_directories(test_mapping PRIVATE
        "${CMAKE_CURRENT_SOURCE_DIR}/.."
        ${_opentime_test_harness_dir})
    add_test(NAME mapping_tests COMMAND test_mapping)

    add_executable(test_topology tests/test_topology.c)
    target_link_libraries(test_topology PRIVATE topology opentime curve)
    target_include_directories(test_topology PRIVATE
        "${CMAKE_CURRENT_SOURCE_DIR}/.."
        ${_opentime_test_harness_dir})
    add_test(NAME topology_tests COMMAND test_topology)
endif()
