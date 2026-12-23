cmake_minimum_required(VERSION 3.17)

project(opentime_c
    VERSION 0.1.0
    LANGUAGES C
    DESCRIPTION "OpenTime library - continuous 1D metric space tools (C port)"
)

set(CMAKE_C_STANDARD 17)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_C_EXTENSIONS OFF)

if(MSVC)
    add_compile_options(/W4 /WX)
else()
    add_compile_options(-Wall -Wextra -Wpedantic -Werror)
endif()

add_library(opentime INTERFACE)
target_include_directories(opentime INTERFACE
    $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/..>
    $<INSTALL_INTERFACE:include>
)
if(UNIX)
    target_link_libraries(opentime INTERFACE m)
endif()

include(CTest)
if(BUILD_TESTING)
    add_executable(test_ordinate tests/test_ordinate.c)
    target_link_libraries(test_ordinate PRIVATE opentime)
    add_test(NAME test_ordinate COMMAND test_ordinate)

    add_executable(test_interval tests/test_interval.c)
    target_link_libraries(test_interval PRIVATE opentime)
    add_test(NAME test_interval COMMAND test_interval)

    add_executable(test_transform tests/test_transform.c)
    target_link_libraries(test_transform PRIVATE opentime)
    add_test(NAME test_transform COMMAND test_transform)
endif()
