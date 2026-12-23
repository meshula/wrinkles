cmake_minimum_required(VERSION 3.20)

project(wrinkles_c
    VERSION 0.1.0
    LANGUAGES C CXX
    DESCRIPTION "Wrinkles C ports - temporal math, curves, mappings, and topology"
)

set(CMAKE_C_STANDARD 17)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_C_EXTENSIONS OFF)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

include(GNUInstallDirs)
include(CTest)
include(CMakePackageConfigHelpers)

if(CMAKE_SOURCE_DIR STREQUAL CMAKE_CURRENT_SOURCE_DIR)
    enable_testing()
endif()

# All component targets are first-party header-only or small static libraries.
add_subdirectory(opentime)
add_subdirectory(treecode)
add_subdirectory(hodographs)
add_subdirectory(curve)
add_subdirectory(topology)

# Make the build-tree include root usable via <opentime/...>, <curve/...>,
# <topology/...>, etc. Installed include dirs come from each target's
# $<INSTALL_INTERFACE:include> or the install destination below.
foreach(_wr_target opentime curve treecode hodographs topology)
    target_include_directories(${_wr_target} INTERFACE
        $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}>
    )
endforeach()

# Umbrella convenience target (exported as Wrinkles::wrinkles_c;
# WrinklesConfig.cmake also exposes the documented Wrinkles::c alias target).
add_library(wrinkles_c INTERFACE)
target_include_directories(wrinkles_c INTERFACE
    $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}>
    $<INSTALL_INTERFACE:${CMAKE_INSTALL_INCLUDEDIR}>
)
target_link_libraries(wrinkles_c INTERFACE
    opentime curve topology treecode hodographs
)

#-----------------------------------------------------------------------------
# Installation / CMake package
#-----------------------------------------------------------------------------

install(TARGETS opentime curve topology treecode hodographs wrinkles_c
    EXPORT WrinklesTargets
    ARCHIVE DESTINATION ${CMAKE_INSTALL_LIBDIR}
    LIBRARY DESTINATION ${CMAKE_INSTALL_LIBDIR}
    RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR}
    INCLUDES DESTINATION ${CMAKE_INSTALL_INCLUDEDIR}
)

install(FILES
    ${CMAKE_CURRENT_SOURCE_DIR}/opentime/dbg_print.h
    ${CMAKE_CURRENT_SOURCE_DIR}/opentime/dual.h
    ${CMAKE_CURRENT_SOURCE_DIR}/opentime/interval.h
    ${CMAKE_CURRENT_SOURCE_DIR}/opentime/lerp.h
    ${CMAKE_CURRENT_SOURCE_DIR}/opentime/opentime.h
    ${CMAKE_CURRENT_SOURCE_DIR}/opentime/ordinate.h
    ${CMAKE_CURRENT_SOURCE_DIR}/opentime/projection_result.h
    ${CMAKE_CURRENT_SOURCE_DIR}/opentime/transform.h
    ${CMAKE_CURRENT_SOURCE_DIR}/opentime/util.h
    DESTINATION ${CMAKE_INSTALL_INCLUDEDIR}/opentime
)

install(FILES
    ${CMAKE_CURRENT_SOURCE_DIR}/curve/bezier_curve.h
    ${CMAKE_CURRENT_SOURCE_DIR}/curve/bezier_math.h
    ${CMAKE_CURRENT_SOURCE_DIR}/curve/control_point.h
    ${CMAKE_CURRENT_SOURCE_DIR}/curve/curve_lib.h
    ${CMAKE_CURRENT_SOURCE_DIR}/curve/epsilon.h
    ${CMAKE_CURRENT_SOURCE_DIR}/curve/linear_curve.h
    DESTINATION ${CMAKE_INSTALL_INCLUDEDIR}/curve
)

install(FILES
    ${CMAKE_CURRENT_SOURCE_DIR}/topology/mapping.h
    ${CMAKE_CURRENT_SOURCE_DIR}/topology/topology.h
    ${CMAKE_CURRENT_SOURCE_DIR}/topology/topology_lib.h
    DESTINATION ${CMAKE_INSTALL_INCLUDEDIR}/topology
)

install(FILES
    ${CMAKE_CURRENT_SOURCE_DIR}/treecode/binary_tree.h
    ${CMAKE_CURRENT_SOURCE_DIR}/treecode/treecode.h
    ${CMAKE_CURRENT_SOURCE_DIR}/treecode/treecode_lib.h
    DESTINATION ${CMAKE_INSTALL_INCLUDEDIR}/treecode
)

install(FILES
    ${CMAKE_CURRENT_SOURCE_DIR}/hodographs/hodographs.h
    DESTINATION ${CMAKE_INSTALL_INCLUDEDIR}/hodographs
)

install(FILES
    ${CMAKE_CURRENT_SOURCE_DIR}/wrinkles_c.h
    DESTINATION ${CMAKE_INSTALL_INCLUDEDIR}
)

install(EXPORT WrinklesTargets
    FILE WrinklesTargets.cmake
    NAMESPACE Wrinkles::
    DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/Wrinkles
)

configure_package_config_file(
    ${CMAKE_CURRENT_SOURCE_DIR}/cmake/WrinklesConfig.cmake.in
    ${CMAKE_CURRENT_BINARY_DIR}/WrinklesConfig.cmake
    INSTALL_DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/Wrinkles
)

write_basic_package_version_file(
    ${CMAKE_CURRENT_BINARY_DIR}/WrinklesConfigVersion.cmake
    VERSION ${PROJECT_VERSION}
    COMPATIBILITY SameMajorVersion
)

install(FILES
    ${CMAKE_CURRENT_BINARY_DIR}/WrinklesConfig.cmake
    ${CMAKE_CURRENT_BINARY_DIR}/WrinklesConfigVersion.cmake
    DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/Wrinkles
)

if(BUILD_TESTING)
    set(_wr_consumer_harness "${CMAKE_CURRENT_SOURCE_DIR}/opentime/tests")
    add_executable(test_consumer_c tests/test_consumer.c)
    target_link_libraries(test_consumer_c PRIVATE wrinkles_c)
    target_include_directories(test_consumer_c PRIVATE
        ${CMAKE_CURRENT_SOURCE_DIR} ${_wr_consumer_harness})
    add_test(NAME consumer_c_headers COMMAND test_consumer_c)

    add_executable(test_consumer_cpp tests/test_consumer.cpp)
    target_link_libraries(test_consumer_cpp PRIVATE wrinkles_c)
    target_include_directories(test_consumer_cpp PRIVATE
        ${CMAKE_CURRENT_SOURCE_DIR} ${_wr_consumer_harness})
    add_test(NAME consumer_cpp_headers COMMAND test_consumer_cpp)
endif()
