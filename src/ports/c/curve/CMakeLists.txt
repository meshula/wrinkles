cmake_minimum_required(VERSION 3.17)

project(curve_c
    VERSION 0.1.0
    LANGUAGES C
    DESCRIPTION "Curve library - 2D bezier and linear curves (C port)"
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

add_library(curve INTERFACE)
target_include_directories(curve INTERFACE
    $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/..>
    $<INSTALL_INTERFACE:include>
)
target_link_libraries(curve INTERFACE opentime hodographs)
if(UNIX)
    target_link_libraries(curve INTERFACE m)
endif()

include(CTest)
if(BUILD_TESTING)
    set(_opentime_test_harness_dir "${CMAKE_CURRENT_SOURCE_DIR}/../opentime/tests")

    add_executable(test_control_point tests/test_control_point.c)
    target_link_libraries(test_control_point PRIVATE curve opentime)
    target_include_directories(test_control_point PRIVATE ${_opentime_test_harness_dir})
    add_test(NAME control_point_tests COMMAND test_control_point)

    add_executable(test_bezier_math tests/test_bezier_math.c)
    target_link_libraries(test_bezier_math PRIVATE curve opentime)
    target_include_directories(test_bezier_math PRIVATE ${_opentime_test_harness_dir})
    add_test(NAME bezier_math_tests COMMAND test_bezier_math)

    add_executable(test_linear_curve tests/test_linear_curve.c)
    target_link_libraries(test_linear_curve PRIVATE curve opentime)
    target_include_directories(test_linear_curve PRIVATE ${_opentime_test_harness_dir})
    add_test(NAME linear_curve_tests COMMAND test_linear_curve)

    add_executable(test_bezier_curve tests/test_bezier_curve.c)
    target_link_libraries(test_bezier_curve PRIVATE curve opentime)
    target_include_directories(test_bezier_curve PRIVATE ${_opentime_test_harness_dir})
    add_test(NAME bezier_curve_tests COMMAND test_bezier_curve)
endif()
