//! The standard files' tests: each language's window procedure, on forms
//! that the tests make and never show

const std = @import("std");

const rstd = @import("rstd");

const standard_dir = "src/code/standard";

/// Adds to `step` the tests of the standard Zig file, with `rstd_mod` for
/// its Win32, and the program that tests the standard C files, on a Windows `target`
pub fn add(b: *std.Build, step: *std.Build.Step, target: std.Build.ResolvedTarget, optimize: std.lang.Optimize, rstd_mod: rstd.buildutils.DepModule) void {
    if (target.result.os.tag != .windows) return;

    const form_mod = b.createModule(.{ .root_source_file = b.path(standard_dir ++ "/riptide_form.zig"), .target = target, .optimize = optimize });
    rstd_mod.addImportToModule(form_mod);
    const zig_mod = b.createModule(.{ .root_source_file = b.path(standard_dir ++ "/_test/window.zig"), .target = target, .optimize = optimize });
    rstd_mod.addImportToModule(zig_mod);
    zig_mod.addImport("riptide_form", form_mod);
    const zig_tests = b.addTest(.{ .name = "standard-zig-test", .root_module = zig_mod });
    step.dependOn(&b.addRunArtifact(zig_tests).step);

    const c_mod = b.createModule(.{ .target = target, .optimize = optimize, .link_libc = true });
    c_mod.addCSourceFiles(.{
        .root = b.path(standard_dir),
        .files = &.{ "_test/window.c", "riptide_form.c" },
        .flags = &.{ "-std=c11", "-Wall", "-Wextra", "-Werror", "-DUNICODE", "-D_UNICODE" },
    });
    c_mod.linkSystemLibrary("user32", .{ .use_pkg_config = .no });
    c_mod.linkSystemLibrary("gdi32", .{ .use_pkg_config = .no });
    c_mod.linkSystemLibrary("comctl32", .{ .use_pkg_config = .no });
    const c_tests = b.addExecutable(.{ .name = "standard-c-test", .root_module = c_mod });
    const run_c = b.addRunArtifact(c_tests);
    run_c.expectExitCode(0);
    step.dependOn(&run_c.step);
}
