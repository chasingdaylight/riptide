const std = @import("std");

pub const zon = @import("../build.zig.zon");
pub const rstd = @import("rstd");
const examples = @import("examples.zig");
const standard_tests = @import("standard_tests.zig");
const tree_sitter = @import("tree_sitter.zig");

const rstdbuild = rstd.buildutils;

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const options = b.addOptions();
    options.addOption([]const u8, "version", zon.version);
    // for the tests that compare the examples' generated code with their forms
    options.addOptionPathUntracked("examples_dir", b.path("examples"));
    // for the tests that run a build, as there may be no Zig on PATH
    options.addOption([]const u8, "zig_exe", b.graph.zig_exe);

    const mod = b.createModule(.{
        .root_source_file = b.path("src/__root__.zig"),
        .target = target,
        .optimize = optimize,
    });
    mod.addOptions("build_options", options);

    // rstd (vendor/rstd): rgl draws the interface; no Vulkan back end yet
    const rstd_mod = try rstdbuild.addRstd(b, target, null, false, .{ .optimize = optimize, .blas_cores = .none });
    rstd_mod.addImportToModule(mod);
    // reads forms (src/code) and the editor's files (src/syntax), with the grammars' queries
    mod.addImport("tree_sitter", tree_sitter.module(b, target, optimize));
    mod.addImport("tree_sitter_queries", tree_sitter.queriesModule(b));

    const exe = b.addExecutable(.{ .name = "riptide", .root_module = mod, .win32_manifest = b.path("src/riptide.manifest") });
    b.installArtifact(exe);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();
    b.step("run", "Run riptide").dependOn(&run_cmd.step);

    const tests = b.addTest(.{ .name = "riptide-test", .root_module = mod });
    const run_tests = b.addRunArtifact(tests);
    // the tests read the examples, which are not inputs of the step
    run_tests.has_side_effects = true;
    const test_step = b.step("test", "Run riptide's unit tests and the standard files' tests");
    test_step.dependOn(&run_tests.step);
    standard_tests.add(b, test_step, target, optimize, rstd_mod);

    try examples.add(b, optimize);
}
