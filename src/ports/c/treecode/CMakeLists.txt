cmake_minimum_required(VERSION 3.17)

project(treecode_c
    VERSION 0.1.0
    LANGUAGES C
    DESCRIPTION "Treecode library - binary tree path encoding (C port)"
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

add_library(treecode INTERFACE)
target_include_directories(treecode INTERFACE
    $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/..>
    $<INSTALL_INTERFACE:include>
)
if(UNIX)
    target_link_libraries(treecode INTERFACE m)
endif()

include(CTest)
if(BUILD_TESTING)
    set(_opentime_test_harness_dir "${CMAKE_CURRENT_SOURCE_DIR}/../opentime/tests")

    add_executable(test_treecode tests/test_treecode.c)
    target_link_libraries(test_treecode PRIVATE treecode)
    target_include_directories(test_treecode PRIVATE ${_opentime_test_harness_dir})
    add_test(NAME treecode_tests COMMAND test_treecode)

    add_executable(test_binary_tree tests/test_binary_tree.c)
    target_link_libraries(test_binary_tree PRIVATE treecode)
    target_include_directories(test_binary_tree PRIVATE ${_opentime_test_harness_dir})
    add_test(NAME binary_tree_tests COMMAND test_binary_tree)
endif()
