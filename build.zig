//! Build script for wrinkles project

const std = @import("std");

/// check for the `dot` program on $PATH
fn graphviz_dot_on_path(
    allocator: std.mem.Allocator,
    io: std.Io,
) ?[]const u8
{
    const result = std.process.run(
        allocator,
        io,
        .{
            .argv = &[_][]const u8{
                "which",
                "dot",
            },
        }
    ) catch return null;

    if (result.term.exited == 0) 
    {
        const path = std.mem.trim(
            u8,
            result.stdout,
            "\n ",
        );
        return path;
    }

    return null;
}

/// build options for the wrinkles project
pub const Options = struct {
    optimize: std.builtin.OptimizeMode,
    target: std.Build.ResolvedTarget,

    /// select which tests to run
    test_filter: ?[]const u8 = null,

    // common build steps to attach artifacts to

    /// unit test step
    test_step: *std.Build.Step,
    /// documentation generation step
    all_docs_step: *std.Build.Step,
    /// code check step (for zls)
    all_check_step: *std.Build.Step,
};

/// c-code compilation arguments
const C_ARGS = [_][]const u8{
    "-std=c11",
    "-fno-sanitize=undefined",
};

/// sign the executable
// pub fn codesign_step_for(
//     install_exe_step: *std.Build.Step,
//     comptime name: []const u8,
//     b: *std.Build,
// ) *std.Build.Step
// {
//     const codesign = b.addSystemCommand(&.{"codesign"});
//     codesign.addArgs(
//         &.{"-f", "-s", "-", "zig-out/bin/" ++ name  }
//     );
//     codesign.step.dependOn(install_exe_step);
//
//     return &codesign.step;
// }

/// Returns the result of running `git rev-parse HEAD`
pub fn rev_HEAD(
    allocator: std.mem.Allocator,
    io: std.Io,
) ![]const u8
{
    const max = 1024 ;
    const dirg = try std.Io.Dir.cwd().openDir(io, ".git", .{});

    const head_file = std.mem.trim(
        u8,
        try dirg.readFileAlloc(
            io,
            "HEAD",
            allocator,
            .limited(max),
        ),
        "\n",
    );

    // trim spaces and newlines out of returned string
    return std.mem.trim(
        u8,
        try dirg.readFileAlloc(
            io,
            head_file[5..],
            allocator,
            .limited(max),
        ),
        "\n",
    );
}

/// build an executable (or a static library for wasm targets) with install,
/// run, docs and check steps
pub fn executable(
    b: *std.Build,
    comptime name: []const u8,
    comptime description: []const u8,
    comptime main_file_name: []const u8,
    options: Options,
    module_deps: []const std.Build.Module.Import,
) !void
{
    const exe = (
        if (options.target.result.cpu.arch.isWasm())
            b.addLibrary(
                .{
                    .name = name,
                    .root_module = b.createModule(
                        .{
                            .root_source_file = b.path(main_file_name),
                            .target = options.target,
                            .optimize = options.optimize,
                        }
                    ),
                    .linkage = .static,
                },
            )
        else b.addExecutable(
            .{
                .name = name,
                .root_module = b.createModule(
                    .{
                        .root_source_file = b.path(main_file_name),
                        .target = options.target,
                        .optimize = options.optimize,
                    },
                ),
            },
        )
    );

    for (module_deps)
        |mod|
    {
        exe.root_module.addImport(mod.name, mod.module);
    }

    exe.lto = .none;

    // run and install the executable (not for wasm targets)
    if (options.target.result.cpu.arch.isWasm() == false)
    {
        // an install step specifically for the executable
        const install_exe_step = b.addInstallArtifact(
            exe,
            .{},
        );
        var install_step = b.step(
            "install-" ++ name,
            "Install " ++ name ++ ": " ++ description,
        );
        install_step.dependOn(&install_exe_step.step);
        b.getInstallStep().dependOn(install_step);

        // a run step specifically for the executable
        var run_step = b.step(
            "run-" ++ name,
            "Run " ++ name ++ ": " ++ description,
        );
        var run_cmd = b.addRunArtifact(exe);
        run_step.dependOn(&run_cmd.step);

        // pass commandline arguments to the executable
        // zig build blah-run -- arg1 arg2 etc
        run_cmd.addPassthruArgs();
    }

    // docs
    {
        const install_docs = b.addInstallDirectory(
            .{
                .source_dir = exe.getEmittedDocs(),
                .install_dir = .prefix,
                .install_subdir = "docs",
            },
        );

        const docs_step = b.step(
            "docs_exe_" ++ name,
            (
                  "Copy documentation artifacts to prefix path for " 
                  ++ name
            ),
        );
        docs_step.dependOn(&install_docs.step);
    }

    // zls check
    {
        options.all_check_step.dependOn(&exe.step);
    }
}

/// options for module_with_tests_and_artifact
pub const CreateModuleOptions = struct {
    b: *std.Build,
    options: Options,
    /// file path to root source file
    fpath: []const u8,
    deps: []const std.Build.Module.Import = &.{},
};

/// Build a C17 static library from the C port sources for the Zig build.
fn c_port_library(
    b: *std.Build,
    options: Options,
    comptime name: []const u8,
    comptime files: []const []const u8,
) *std.Build.Step.Compile {
    const mod = b.createModule(
        .{
            .target = options.target,
            .optimize = options.optimize,
            .link_libc = true,
        },
    );
    mod.addIncludePath(b.path("src/ports/c"));
    mod.addCSourceFiles(
        .{
            .files = files,
            .flags = &.{
                "-std=c17",
                "-fno-sanitize=undefined",
                "-Wall",
                "-Wextra",
                "-Wpedantic",
                "-Werror",
                "-Wconversion",
                "-Wsign-conversion",
                "-Wdouble-promotion",
                "-Wcast-qual",
                "-Wcast-align",
                "-Wundef",
                "-Wshadow",
            },
        },
    );
    return b.addLibrary(
        .{
            .name = name,
            .root_module = mod,
            .linkage = .static,
        },
    );
}

/// build a submodule w/ unit tests, docs, and the check step (for zls)
pub fn module_with_tests_and_artifact(
    comptime name: []const u8,
    opts: CreateModuleOptions,
) *std.Build.Module
{
    const mod = opts.b.addModule(
        name,
        .{
            .root_source_file = opts.b.path(opts.fpath),
            .imports = opts.deps,
            .optimize = opts.options.optimize,
            .target = opts.options.target,
        },
    );

    // add dependencies to test
    for (opts.deps)
        |dep_mod|
    {
        mod.addImport(
            dep_mod.name,
            dep_mod.module,
        );
    }

    // unit tests for the module
    const mod_unit_tests = unit_tests: 
    {
        const mod_unit_tests = opts.b.addTest(
            .{
                .name = "test-" ++ name,
                .root_module = mod,
                .filters = &.{
                    opts.options.test_filter orelse &.{},
                },
            },
        );

        // test runner step
        const run_unit_tests = opts.b.addRunArtifact(mod_unit_tests);

        const mod_test_step = opts.b.step(
            "test-" ++ name,
            "Run unit tests for " ++ name,
        );
        mod_test_step.dependOn(&run_unit_tests.step);
        opts.options.test_step.dependOn(mod_test_step);

        // also install the test binary for lldb needs
        const install_test_bin = opts.b.addInstallArtifact(
            mod_unit_tests,
            .{},
        );

        // always install the tests
        opts.options.test_step.dependOn(&install_test_bin.step);

        break :unit_tests mod_unit_tests;
    };

    // docs
    {
        const install_docs = opts.b.addInstallDirectory(
            .{
                .source_dir = mod_unit_tests.getEmittedDocs(),
                .install_dir = .prefix,
                .install_subdir = "docs/" ++ name,
            },
        );

        // each module gets an individual docs step
        const docs_step = opts.b.step(
            "docs-" ++ name,
            "Copy documentation artifacts to prefix path",
        );
        docs_step.dependOn(&install_docs.step);
        opts.options.all_docs_step.dependOn(docs_step);
    }

    // zls checks
    {
        opts.options.all_check_step.dependOn(&mod_unit_tests.step);
    }

    return mod;
}

/// Compiles an executable from C++
fn cpp_binary(
    b: *std.Build,
    options: Options,
    opentimelineio_cpp: *std.Build.Step.Compile,
    comptime name: []const u8,
    cpp_file_path: []const u8,
    run_desc: []const u8,
) *std.Build.Step.Compile
{
    const exe_cpp = b.createModule(
        .{
            .optimize = options.optimize,
            .target = options.target,
            .link_libc = true,
            .link_libcpp = true,
        },
    );
    exe_cpp.addCSourceFile(
        .{
            .file = b.path(cpp_file_path),
            .language = .cpp,
            .flags = &.{"--std=c++17"},
        }
    );
    exe_cpp.addIncludePath(b.path("src/language_bindings/cpp/include"));
    exe_cpp.addIncludePath(b.path("src/language_bindings/c"));

    const exe = b.addExecutable(
        .{
            .name = name,
            .root_module = exe_cpp,
        },
    );

    exe.root_module.linkLibrary(opentimelineio_cpp);
    exe.root_module.link_libcpp = true;

    const install_exe_step = b.addInstallArtifact(
        exe,
        .{},
    );
    b.getInstallStep().dependOn(&install_exe_step.step);

    var run_step = b.step(
        "run-" ++ name,
        run_desc,
    );
    var run_cmd = b.addRunArtifact(exe);
    run_step.dependOn(&run_cmd.step);
    run_cmd.addPassthruArgs();

    return exe;
}

/// Compiles all the C++ Code
/// @TODO: move this into a downstream repo
fn cpp_bindings_and_examples(
    b: *std.Build,
    options: Options,
    opentimelineio_c_static: *std.Build.Step.Compile,
    test_output: bool,
) !void
{
    // C++ binding library
    const opentimelineio_cpp = b.addLibrary(
        .{
            .name = "opentimelineio-cpp",
            .linkage = .static,
            .root_module = b.createModule(
                .{
                    .target = options.target,
                    .optimize = options.optimize,
                    .link_libcpp = true,
                },
            ),
        },
    );

    opentimelineio_cpp.root_module.addCSourceFile(
        .{
            .file = b.path(
                "src/language_bindings/cpp/src/opentimelineio.cpp"
            ),
            .flags = &.{"-std=c++17"},
            .language = .cpp,
        },
    );
    opentimelineio_cpp.root_module.addIncludePath(
        b.path("src/language_bindings/cpp/include"),
    );
    opentimelineio_cpp.root_module.addIncludePath(
        b.path("src/language_bindings/c"),
    );

    opentimelineio_cpp.root_module.linkLibrary(opentimelineio_c_static);

    b.installArtifact(opentimelineio_cpp);

    // C++ example: cpp-otio-hierarchy-view
    {
        _ = cpp_binary(
            b,
            options,
            opentimelineio_cpp,
            "cpp-otio-hierarchy-view",
            "src/language_bindings/cpp/src/examples/otio_hierarchy_view.cpp",
            "Run C++ timeline hierarchy viewer",
        );
    }

    // C++ example: cpp-otio-measure-timeline
    {
        _ = cpp_binary(
            b,
            options,
            opentimelineio_cpp,
            "cpp-otio-measure-timeline",
            "src/language_bindings/cpp/src/examples/otio_measure_timeline.cpp",
            "Run C++ timeline measurement tool",
        );
    }

    // C++ example: cpp-otiocat
    {
        _ = cpp_binary(
            b,
            options,
            opentimelineio_cpp,
            "cpp-otiocat",
            "src/language_bindings/cpp/src/examples/otiocat.cpp",
            "Run C++ timeline format viewer",
        );
    }

    // C++ unit tests
    {
        const cpp_test_exe = cpp_binary(
            b,
            options,
            opentimelineio_cpp,
            "cpp-test-opentimelineio",
            "src/language_bindings/cpp/test/test_opentimelineio.cpp",
            "Run C++ timeline format viewer",
        );

        // Run the C++ tests with a sample file
        const run_cpp_tests = b.addRunArtifact(cpp_test_exe);
        run_cpp_tests.addArg("sample_otio_files/multiple_track.otio");

        // expectExitCode(0) hides the output and just checks the exit code
        if (!test_output)
        {
            run_cpp_tests.expectExitCode(0);
        }

        const cpp_test_step = b.step(
            "test-cpp",
            "Run C++ binding unit tests",
        );
        cpp_test_step.dependOn(&run_cpp_tests.step);

        // @TODO: add a filter that can catch the CPP Tests
        if (options.test_filter == null) 
        {
            options.test_step.dependOn(cpp_test_step);
        }
    }
}

/// main entry point for building wrinkles
pub fn build(
    b: *std.Build,
) !void
{
    //
    // Options and system checks
    //
    const options = Options{
        .optimize = b.standardOptimizeOption(.{}),
        .target = b.standardTargetOptions(.{}),
        .test_filter = b.option(
            []const u8,
            "test-filter",
            "filter for tests to run",
        ) orelse null,

        // steps
        .test_step = b.step(
            "test",
            "step to run all unit tests",
        ),
        .all_docs_step = b.step(
            "docs",
            "build the documentation for the entire library",
        ),
        .all_check_step = b.step(
            "check",
            "Check if everything compiles",
        ),
    };

    // C17 temporal foundations: build and install the C port through Zig.
    // The conformance test links the topology/mapping C core only; the Zig
    // curve module already links src/hodograph/hodographs.c, so including the
    // C port's hodographs.c in the same test would duplicate symbols.
    const wrinkles_c_lib = c_port_library(b, options, "wrinkles_c", &.{
        "src/ports/c/topology/mapping.c",
        "src/ports/c/topology/topology.c",
        "src/ports/c/hodographs/hodographs.c",
    });
    b.installArtifact(wrinkles_c_lib);

    const c_port_headers = [_][]const u8{
        "wrinkles_c.h",
        "opentime/dbg_print.h",
        "opentime/dual.h",
        "opentime/interval.h",
        "opentime/lerp.h",
        "opentime/opentime.h",
        "opentime/ordinate.h",
        "opentime/projection_result.h",
        "opentime/transform.h",
        "opentime/util.h",
        "curve/bezier_curve.h",
        "curve/bezier_math.h",
        "curve/control_point.h",
        "curve/curve_lib.h",
        "curve/epsilon.h",
        "curve/linear_curve.h",
        "topology/mapping.h",
        "topology/topology.h",
        "topology/topology_lib.h",
        "treecode/binary_tree.h",
        "treecode/treecode.h",
        "treecode/treecode_lib.h",
        "hodographs/hodographs.h",
    };
    for (c_port_headers) |header_rel| {
        const install_header = b.addInstallHeaderFile(
            b.path(b.fmt("src/ports/c/{s}", .{header_rel})),
            header_rel,
        );
        b.getInstallStep().dependOn(&install_header.step);
    }

    const build_options = b.addOptions();
    {
        // configure build options (flags from commandline and such)
        build_options.addOption(
            []const u8,
            "hash",
            (
                    rev_HEAD(b.allocator, b.graph.io) 
                    catch "COULDNT READ HASH"
            ),
        );

        const graphviz_path = b.option(
            []const u8,
            "graphviz_path",
            (
             "path to the `dot` executable from graphviz. Used to generate "
             ++ "diagrams of temporal hierarchies."
            ),
        ) orelse graphviz_dot_on_path(b.allocator, b.graph.io);

        // if (graphviz_path == null) 
        // {
        //     std.log.warn(
        //         "`dot` program not on path and not passed in, disabling"
        //         ++ " graphviz/dot support.\n",
        //         .{}
        //     );
        // }

        build_options.addOption(
            ?[]const u8,
            "graphviz_dot_path",
            graphviz_path,
        );

        const debug_graph_construction_trace_messages = b.option(
            bool,
            "debug_graph_construction_trace_messages",
            (
                              "print OTIO graph traversal trace info during "
                              ++ "projection operator construction.  Implies "
                              ++ "-Ddebug_print_messages=true"
            ),
        ) orelse false;

        build_options.addOption(
            bool,
            "debug_graph_construction_trace_messages",
            debug_graph_construction_trace_messages,
        );

        const debug_print_messages = b.option(
            bool,
            "debug-print-messages",
            "enable print messages from opentime.dbg_print",
        ) orelse false;

        build_options.addOption(
            bool,
            "debug_print_messages",
            debug_print_messages,
        );

        const write_test_wavs = b.option(
            bool,
            "write-sampling-test-wave_files",
            "write data generated by sampling unit tests out"
            ++ " to wave files for manual inspection",
        ) orelse false;

        build_options.addOption(
            bool, 
            "write_sampling_test_wave_files",
            write_test_wavs,
        );

        // Unset by default: tests write artifacts to a temporary directory
        // that is removed afterwards (see src/test_output.zig).
        const test_data_out_dir = b.option(
            []const u8,
            "test-data-out-dir",
            "Directory to write test artifacts to and keep for inspection "
            ++ "(wavs, dot graphs/pngs, curve json).  Default: a temporary "
            ++ "directory that is removed after each test."
            ,
        );

        build_options.addOption(
            ?[]const u8,
            "test_data_out_dir",
            test_data_out_dir,
        );

        const include_production_tests = b.option(
            bool,
            "include-production-tests",
            "Include production_test_files in roundtrip tests (large files, default: false)",
        ) orelse false;

        build_options.addOption(
            bool,
            "include_production_tests",
            include_production_tests,
        );
    }

    const test_output = b.option(
        bool,
        "test-output",
        "Show test output including roundtrip tests (default: false, tests run silently)",
    ) orelse false;

    build_options.addOption(
        bool,
        "test_output",
        test_output,
    );

    // create module turns the options into a module that can be linked into
    // stuff.  Bafflingly, without this you get "this is in multiple files"
    // error.
    const build_options_mod = build_options.createModule();

    // Shared output-location helpers for unit tests that write files.
    const test_output_mod = b.createModule(
        .{
            .root_source_file = b.path("src/test_output.zig"),
            .target = options.target,
            .optimize = options.optimize,
            .imports = &.{
                .{ .name = "build_options", .module = build_options_mod },
            },
        },
    );

    //
    // submodules and dependencies
    //

    const comath_dep = b.dependency(
        "comath",
        .{},
    );

    const wav_dep = b.dependency(
        "zig_wav_io",
        .{
            .target = options.target,
            .optimize = options.optimize,
        },
    ).module("wav_io");

    const string_stuff = module_with_tests_and_artifact(
        "string_stuff",
        .{
            .b = b,
            .options = options,
            .fpath = "src/string_stuff.zig",
            .deps = &.{},
        },
    );
        
    const kissfft = mod: {
        const dep_kissfft = b.dependency(
            "kissfft",
            .{ 
                .target = options.target,
                .optimize = options.optimize,
            },
        );

        const kissfft_translate_c = b.addTranslateC(
            .{
                .optimize = options.optimize,
                .target = options.target,
                .root_source_file = dep_kissfft.path("kiss_fft.h"),
            },
        );

        kissfft_translate_c.addIncludePath(
            dep_kissfft.path(".")
        );
        kissfft_translate_c.addIncludePath(
            dep_kissfft.path("src")
        );

        break :mod b.addLibrary(
            .{
                .name = "kissfft",
                .root_module = b.createModule(
                    .{
                        .root_source_file = b.path(
                            "libs/wrapped_kissfft.zig"
                        ),
                        .target = options.target,
                        .optimize = options.optimize,
                        .imports = &.{
                            .{
                                .name = "kisfft_c",
                                .module = kissfft_translate_c.createModule(),
                            },
                        },
                    },
                ),
                .linkage = .static,
            },
        );

        // @TODO: fix the WASM build
        // if (options.target.result.cpu.arch.isWasm())
        // {
        //     kissfft.addSystemIncludePath(
        //         ziis.fetchEmSdkIncludePath(
        //             options.dep_ziis.?,
        //             options.optimize,
        //             options.target,
        //         )
        //     );
        // }
    };

        const treecode = module_with_tests_and_artifact(
            "treecode",
            .{
                .b = b,
                .options = options,
                .fpath = "src/treecode/root.zig",
                .deps = &.{
                    .{ .name = "test_output", .module = test_output_mod },
                    .{ .name = "build_options", .module = build_options_mod},
                },
                },
            );

        const opentime = module_with_tests_and_artifact(
            "opentime",
            .{
                .b = b,
                .options = options,
                .fpath = "src/opentime/root.zig",
                .deps = &.{
                    .{ .name = "string_stuff", .module = string_stuff },
                    .{ .name = "comath", .module = comath_dep.module("comath") },
                    .{ .name = "build_options", .module = build_options_mod},
                },
                },
            );

        const hodographs = mod: {
            const hodographs_mod = b.createModule(
                .{
                    .root_source_file = b.path(
                        "src/hodograph/hodographs.zig",
                    ),
                    .target = options.target,
                    .optimize = options.optimize,
                    .link_libc = true,
                },
            );
            hodographs_mod.addCSourceFile(
                .{
                    .file = b.path("src/hodograph/hodographs.c"),
                    .flags = &.{},
                },
            );
            hodographs_mod.addIncludePath(b.path("src/hodograph"));

            break :mod b.addLibrary(
               .{
                   .name = "hodographs",
                   .root_module = hodographs_mod,
                   .linkage = .static,
               },
           );
        };
        b.installArtifact(hodographs);

        const curve = module_with_tests_and_artifact(
            "curve",
            .{
                .b = b,
                .options = options,
                .fpath = "src/curve/root.zig",
                .deps = &.{
                    .{ .name = "test_output", .module = test_output_mod },
                    .{ .name = "hodographs", .module = hodographs.root_module },
                    .{ .name = "string_stuff", .module = string_stuff },
                    .{ .name = "opentime", .module = opentime },
                    .{ .name = "comath", .module = comath_dep.module("comath") },
                },
            },
        );

        const libsamplerate = mod: {
            const dep_libsamplerate = b.dependency(
                "libsamplerate",
                .{
                    .target = options.target,
                    .optimize = options.optimize,
                },
            );

            const libsamplerate_mod = b.createModule(
                .{
                    .target = options.target,
                    .optimize = options.optimize,
                    .root_source_file = b.path(
                        "libs/wrapped_libsamplerate/wrapped_libsamplerate.zig",
                    ),
                    .link_libc = true,
                },
            );
            libsamplerate_mod.addCSourceFile(
                .{
                    .file = b.path("libs/wrapped_libsamplerate/wrapped_libsamplerate.c"),
                    .flags = &.{},
                },
            );
            libsamplerate_mod.addIncludePath(dep_libsamplerate.path("include"));
            libsamplerate_mod.addIncludePath(dep_libsamplerate.path("src"));

            break :mod b.addLibrary(
                .{
                    .name = "libsamplerate",
                    .root_module = libsamplerate_mod,
                },
            );
        };

        const topology = module_with_tests_and_artifact(
            "topology",
            .{
                .b = b,
                .options = options,
                .fpath = "src/topology/root.zig",
                .deps = &.{
                    .{ .name = "opentime", .module = opentime },
                    .{ .name = "curve", .module = curve },
                },
                },
            );

        // C port conformance against the authoritative Zig implementation.
        // Canonical Zig test runner via `zig build test` and the dedicated
        // `test-c-conformance` step.
        if (options.target.result.cpu.arch.isWasm() == false) {
            const c_conformance_core = c_port_library(
                b,
                options,
                "wrinkles_c_conformance",
                &.{
                    "src/ports/c/topology/mapping.c",
                    "src/ports/c/topology/topology.c",
                },
            );

            const c_translate = b.addTranslateC(
                .{
                    .optimize = options.optimize,
                    .target = options.target,
                    .root_source_file = b.path("src/ports/c/wrinkles_c.h"),
                },
            );
            c_translate.addIncludePath(b.path("src/ports/c"));

            const c_conformance_mod = b.createModule(
                .{
                    .root_source_file = b.path(
                        "src/ports/c/tests/zig_conformance_test.zig",
                    ),
                    .target = options.target,
                    .optimize = options.optimize,
                    .link_libc = true,
                    .imports = &.{
                        .{ .name = "opentime", .module = opentime },
                        .{ .name = "curve", .module = curve },
                        .{ .name = "topology", .module = topology },
                        .{ .name = "c_wrinkles", .module = c_translate.createModule() },
                    },
                },
            );
            c_conformance_mod.addIncludePath(b.path("src/ports/c"));
            c_conformance_mod.linkLibrary(c_conformance_core);

            const c_conformance_tests = b.addTest(
                .{
                    .name = "test-c-conformance",
                    .root_module = c_conformance_mod,
                    .filters = &.{
                        options.test_filter orelse &.{},
                    },
                },
            );
            const run_c_conformance_tests = b.addRunArtifact(c_conformance_tests);
            const c_conformance_step = b.step(
                "test-c-conformance",
                "Run Zig/C temporal foundation conformance tests",
            );
            c_conformance_step.dependOn(&run_c_conformance_tests.step);
            options.test_step.dependOn(c_conformance_step);
            options.all_check_step.dependOn(&c_conformance_tests.step);

            const install_c_tests = b.addInstallArtifact(c_conformance_tests, .{});
            options.test_step.dependOn(&install_c_tests.step);
        }

        const sampling = module_with_tests_and_artifact(
            "sampling",
            .{
                .b = b,
                .options = options,
                .fpath = "src/sampling.zig",
                .deps = &.{
                    .{ .name = "test_output", .module = test_output_mod },
                    .{
                        .name = "libsamplerate",
                        .module = libsamplerate.root_module,
                    },
                    .{
                        .name = "kissfft",
                        .module = kissfft.root_module,
                    },
                    .{ .name = "curve", .module = curve },
                    .{ .name = "wav", .module = wav_dep },
                    .{ .name = "opentime", .module = opentime, },
                    .{ .name = "topology", .module = topology, },
                    .{ .name = "build_options", .module = build_options_mod, },
                },
                },
            );

        const opentimelineio = module_with_tests_and_artifact(
            "opentimelineio",
            .{
                .b = b,
                .options = options,
                .fpath = "src/opentimelineio/root.zig",
                .deps = &.{
                    .{ .name = "test_output", .module = test_output_mod },
                    .{ .name = "string_stuff", .module = string_stuff },
                    .{ .name = "opentime", .module = opentime },
                    .{ .name = "curve", .module = curve },
                    .{ .name = "topology", .module = topology },
                    .{ .name = "treecode", .module = treecode },
                    .{ .name = "sampling", .module = sampling },
                    .{ .name = "build_options", .module = build_options_mod},
                },
            },
        );

        const opentimelineio_translate_c = b.addTranslateC(
            .{
                .optimize = options.optimize,
                .target = options.target,
                .root_source_file = b.path(
                    "src/language_bindings/c/opentimelineio_c.h"
                ),
            },
        );

        // Core module that gets build both statically and dynamically for various
        // uses.
        const opentimelineio_c_root_mod = b.createModule(
            .{
                .target = options.target,
                .optimize = options.optimize,
                .root_source_file = b.path(
                    "src/language_bindings/c/opentimelineio_c.zig",
                ),
                .link_libc = true,
                .imports = &.{
                    .{ .name = "opentime", .module=opentime, },
                    .{ .name = "opentimelineio", .module= opentimelineio, },
                    .{ .name = "topology", .module= topology, },
                    .{
                        .name = "opentimelineio_c", 
                        .module = opentimelineio_translate_c.createModule(),
                    },
                },
            }
        );

        // Dynamic library (for C/C++ executables)
        const opentimelineio_c = b.addLibrary(
            .{
                .name = "opentimelineio_c",
                .linkage = .dynamic,
                .root_module = opentimelineio_c_root_mod,
            },
            );
        {
            b.installArtifact(opentimelineio_c);
        }

        // Static library (for Python bindings and static linking)
        const opentimelineio_c_static = b.addLibrary(
            .{
                .name = "opentimelineio_c_static",
                .linkage = .static,
                .root_module = opentimelineio_c_root_mod,
            },
            );
        {
            // Bundle compiler-rt so consumers get __divtf3 and other
            // soft-float symbols
            opentimelineio_c_static.bundle_compiler_rt = true;
            b.installArtifact(opentimelineio_c_static);
        }

        {
            const test_otio_c = b.addTranslateC(
                .{
                    .target = options.target,
                    .optimize = options.optimize,
                    .root_source_file = b.path(
                        "src/language_bindings/c/test_opentimelineio_c.c",
                    ),
                    .link_libc = true,
                },
            );
            const exe = b.addExecutable(
                .{
                    .name = "test-opentimelineio-c",
                    .root_module = test_otio_c.createModule(),
                },
            );
            exe.root_module.linkLibrary(opentimelineio_c_static);

            b.installArtifact(exe);

            const run_exe = b.addRunArtifact(exe);
            run_exe.addArg("sample_otio_files/multiple_track.otio");

            if (options.test_filter == null) {
                options.test_step.dependOn(&run_exe.step);
            }
        }

        // Documentation Module that exposes the others (as a sort of landing page)
        const opentimelineio_docs = module_with_tests_and_artifact(
            "docs",
            .{
                .b = b,
                .options = options,
                .fpath = "src/docs/root.zig",
                .deps = &.{
                    .{ .name = "string_stuff", .module = string_stuff },
                    .{ .name = "opentime", .module = opentime },
                    .{ .name = "opentimelineio", .module = opentimelineio },
                    .{ .name = "curve", .module = curve },
                    .{ .name = "topology", .module = topology },
                    .{ .name = "treecode", .module = treecode },
                    .{ .name = "sampling", .module = sampling },
                    .{ .name = "build_options", .module = build_options_mod},
                },
            },
        );

        {
            const opentimelineio_docs_test = b.addTest(
                .{
                    .name = "test-docs",
                    .root_module = opentimelineio_docs,
                    .filters = &.{
                        options.test_filter orelse &.{},
                    },
                    },
                );
            const install_docs = b.addInstallDirectory(
                .{
                    .source_dir = opentimelineio_docs_test.getEmittedDocs(),
                    .install_dir = .prefix,
                    .install_subdir = "docs",
                },
                );

            // each module gets an individual docs step
            const docs_step = b.step(
                "docs_wrinkles",
                "User-facing documentation for the wrinkles library.",
            );
            docs_step.dependOn(&install_docs.step);
            options.all_docs_step.dependOn(docs_step);
        }

        //
        // executables
        //
        const common_deps:[]const std.Build.Module.Import = &.{
            .{ .name = "build_options", .module = build_options_mod},

            // external deps
            .{ .name = "comath", .module = comath_dep.module("comath") },
            .{ .name = "wav", .module = wav_dep },

            // internal deps
            .{ .name = "string_stuff", .module = string_stuff },
            .{ .name = "opentime", .module = opentime },
            .{ .name = "curve", .module = curve },
            .{ .name = "topology", .module = topology },

            // libraries with c components
            .{ .name = "hodographs", .module = hodographs.root_module },
            .{ .name = "sampling", .module = sampling },

            .{ .name = "opentimelineio", .module = opentimelineio },
        };

        try executable(
            b,
            "otio-leak-test",
            "Memory leak detection test for OTIO parsing",
            "src/apps/otio_leak_test.zig",
            options,
            common_deps,
        );

        try executable(
            b,
            "otio-dump-graph",
            "Dump OTIO file as a graphviz dot graph",
            "src/apps/otio_dump_graph.zig",
            options,
            &.{
                .{ .name = "string_stuff", .module = string_stuff },
                .{ .name = "opentimelineio", .module = opentimelineio },
            },
        );

        try executable(
            b,
            "otio-measure-timeline",
            "Measure and display OTIO timeline durations",
            "src/apps/otio_measure_timeline.zig",
            options,
            &.{
                .{ .name = "string_stuff", .module = string_stuff },
                .{ .name = "opentimelineio", .module = opentimelineio },
                .{ .name = "opentime", .module = opentime },
            },
        );

        try executable(
            b,
            "otio-hierarchy-view",
            "Display OTIO file structure as a tree",
            "src/apps/otio_hierarchy_view.zig",
            options,
            &.{
                .{ .name = "string_stuff", .module = string_stuff },
                .{ .name = "opentimelineio", .module = opentimelineio },
                .{ .name = "opentime", .module = opentime },
                .{ .name = "sampling", .module = sampling },
            },
        );

        try executable(
            b,
            "otiocat",
            "Convert files between formats (.otio, .tl*)",
            "src/apps/otiocat.zig",
            options,
            &.{
                .{ .name = "string_stuff", .module = string_stuff },
                .{ .name = "opentimelineio", .module = opentimelineio },
            },
        );

        // otiocat's own unit tests (also run by `zig build test`)
        {
            const otiocat_tests = b.addTest(
                .{
                    .name = "test_otiocat",
                    .root_module = b.createModule(
                        .{
                            .root_source_file = b.path("src/apps/otiocat.zig"),
                            .target = options.target,
                            .optimize = options.optimize,
                            .imports = &.{
                                .{ .name = "string_stuff", .module = string_stuff },
                                .{ .name = "opentimelineio", .module = opentimelineio },
                            },
                        },
                    ),
                    .filters = &.{
                        options.test_filter orelse &.{},
                    },
                },
            );
            const run_otiocat_tests = b.addRunArtifact(otiocat_tests);
            const otiocat_test_step = b.step(
                "test_otiocat",
                "Run unit tests for otiocat",
            );
            otiocat_test_step.dependOn(&run_otiocat_tests.step);
            options.test_step.dependOn(otiocat_test_step);
        }

        try executable(
            b,
            "otio-lint-tlz",
            "Check whether TLZ/TLCZ bundles are valid",
            "src/apps/otio_lint_tlz.zig",
            options,
            &.{
                .{ .name = "opentimelineio", .module = opentimelineio },
            },
        );

        try executable(
            b,
            "gen-tlz-corpus",
            "Regenerate the TLZ conformance corpus",
            "src/apps/gen_tlz_corpus.zig",
            options,
            &.{
                .{ .name = "opentimelineio", .module = opentimelineio },
            },
        );

        // otio-lint-tlz's own unit tests (also run by `zig build test`)
        {
            const lint_tests = b.addTest(
                .{
                    .name = "test_otio_lint_tlz",
                    .root_module = b.createModule(
                        .{
                            .root_source_file = b.path(
                                "src/apps/otio_lint_tlz.zig",
                            ),
                            .target = options.target,
                            .optimize = options.optimize,
                            .imports = &.{
                                .{ .name = "opentimelineio", .module = opentimelineio },
                            },
                        },
                    ),
                    .filters = &.{
                        options.test_filter orelse &.{},
                    },
                },
            );
            const run_lint_tests = b.addRunArtifact(lint_tests);
            const lint_test_step = b.step(
                "test_otio_lint_tlz",
                "Run unit tests for otio-lint-tlz",
            );
            lint_test_step.dependOn(&run_lint_tests.step);
            options.test_step.dependOn(lint_test_step);
        }

        try executable(
            b,
            "test-roundtrip-leak",
            "Test roundtrip for memory leaks",
            "src/apps/test_roundtrip_leak.zig",
            options,
            &.{
                .{ .name = "opentimelineio", .module = opentimelineio },
            },
        );

        //
        // C++ binding library and examples (not relevant for wasm builds)
        //
        if (options.target.result.cpu.arch.isWasm() == false)
        {
            try cpp_bindings_and_examples(
                b,
                options,
                opentimelineio_c_static,
                test_output,
            );
        }
    }
