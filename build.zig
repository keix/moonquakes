const std = @import("std");
const ver = @import("src/version.zig");

const c_api_symbols = [_][]const u8{
    "mq_version",
    "mq_newstate",
    "mq_close",
    "mq_gc",
    "mq_gettop",
    "mq_settop",
    "mq_type",
    "mq_typename",
    "mq_isnil",
    "mq_isnone",
    "mq_isnoneornil",
    "mq_isboolean",
    "mq_istable",
    "mq_isfunction",
    "mq_isnumber",
    "mq_isinteger",
    "mq_isstring",
    "mq_pushnil",
    "mq_pushboolean",
    "mq_pushinteger",
    "mq_pushnumber",
    "mq_pushlstring",
    "mq_pushstring",
    "mq_pushcfunction",
    "mq_pushvalue",
    "mq_toboolean",
    "mq_tointegerx",
    "mq_tointeger",
    "mq_tonumberx",
    "mq_tonumber",
    "mq_tolstring",
    "mq_load",
    "mq_pcall",
    "mq_newtable",
    "mq_geti",
    "mq_setfield",
    "mq_seti",
    "mq_len",
    "mq_getglobal",
    "mq_setglobal",
};

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const version = std.SemanticVersion.parse(ver.version) catch {
        std.debug.panic("invalid version string in src/version.zig", .{});
    };

    // C API libraries (static + shared)
    const moonquakes_module = b.createModule(.{
        .root_source_file = b.path("src/moonquakes.zig"),
        .target = target,
        .optimize = optimize,
    });
    const c_api_module = b.createModule(.{
        .root_source_file = b.path("src/api/c/exports.zig"),
        .target = target,
        .optimize = optimize,
    });
    c_api_module.addImport("moonquakes", moonquakes_module);

    const c_static = b.addLibrary(.{
        .name = "moonquakes",
        .root_module = c_api_module,
        .linkage = .static,
    });
    c_static.linkLibC();
    b.installArtifact(c_static);

    const c_shared = b.addLibrary(.{
        .name = "moonquakes",
        .root_module = c_api_module,
        .linkage = .dynamic,
        .version = version,
    });
    c_shared.linkLibC();
    b.installArtifact(c_shared);

    const exe_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });

    const exe = b.addExecutable(.{
        .name = "moonquakes",
        .root_module = exe_module,
    });
    exe.rdynamic = true;
    exe.linkLibC();
    exe.linkLibrary(c_static);
    for (c_api_symbols) |symbol| {
        exe.forceUndefinedSymbol(symbol);
    }

    b.installArtifact(exe);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());

    if (b.args) |args| {
        run_cmd.addArgs(args);
    }

    const run_step = b.step("run", "Run the app");
    run_step.dependOn(&run_cmd.step);

    b.getInstallStep().dependOn(
        &b.addInstallHeaderFile(b.path("include/moonquakes.h"), "moonquakes.h").step,
    );

    const clean_step = b.step("clean", "Clean build artifacts");
    const rm_zig_out = b.addRemoveDirTree(b.path("zig-out"));
    const rm_zig_cache = b.addRemoveDirTree(b.path(".zig-cache"));
    clean_step.dependOn(&rm_zig_out.step);
    clean_step.dependOn(&rm_zig_cache.step);

    const test_step = b.step("test", "Run unit tests");

    // Unit tests for moonquakes
    const moonquakes_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/test.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });

    // os.date/os.time reach libc for the host time zone.
    moonquakes_tests.linkLibC();

    const run_moonquakes_tests = b.addRunArtifact(moonquakes_tests);
    test_step.dependOn(&run_moonquakes_tests.step);

    // C API black-box tests: build small C programs against the public header
    // and link them to the static library, then run each as part of `test`.
    const c_test_step = b.step("test-c", "Run C API black-box tests");
    const c_test_names = [_][]const u8{
        "test_string",
        "test_table",
        "test_cfunction",
    };
    for (c_test_names) |c_test_name| {
        const c_test_exe = b.addExecutable(.{
            .name = c_test_name,
            .root_module = b.createModule(.{
                .target = target,
                .optimize = optimize,
            }),
        });
        c_test_exe.addCSourceFile(.{
            .file = b.path(b.fmt("tests/c/{s}.c", .{c_test_name})),
            .flags = &.{ "-std=c99", "-Wall", "-Wextra", "-Werror" },
        });
        c_test_exe.addIncludePath(b.path("include"));
        c_test_exe.linkLibrary(c_static);
        c_test_exe.linkLibC();

        const run_c_test = b.addRunArtifact(c_test_exe);
        c_test_step.dependOn(&run_c_test.step);
        test_step.dependOn(&run_c_test.step);
    }

    // Integration test executables
    const integration_step = b.step("integration", "Run integration tests");
    const test_names = [_][]const u8{
        "basic",
        "arithmetic",
    };

    for (test_names) |test_name| {
        const test_exe = b.addExecutable(.{
            .name = test_name,
            .root_module = b.createModule(.{
                .root_source_file = b.path(b.fmt("tests/{s}.zig", .{test_name})),
                .target = target,
                .optimize = optimize,
            }),
        });

        test_exe.linkLibC();

        const run_test = b.addRunArtifact(test_exe);

        // Individual test steps
        const individual_test_step = b.step(b.fmt("test-{s}", .{test_name}), b.fmt("Run {s} tests", .{test_name}));
        individual_test_step.dependOn(&run_test.step);

        // Add to integration step
        integration_step.dependOn(&run_test.step);
    }
}
