//! The standard files' tests: each language's window procedure, on forms
//! that the tests make and never show

const std = @import("std");

const rstd = @import("rstd");

const CompileCommands = @import("compile_commands.zig");

const standard_dir = "src/code/standard";
const c_flags: []const []const u8 = &.{ "-std=c11", "-Wall", "-Wextra", "-Werror", "-DUNICODE", "-D_UNICODE" };
const c_libraries = [_][]const u8{ "user32", "gdi32", "comctl32" };

/// Adds to `step` the tests of the standard Zig file, with `rstd_mod` for
/// its Win32, and the program that tests the standard C files, on a Windows `target`
pub fn add(b: *std.Build, step: *std.Build.Step, target: std.Build.ResolvedTarget, optimize: std.lang.Optimize, rstd_mod: rstd.buildutils.DepModule, commands: CompileCommands) void {
    if (target.result.os.tag != .windows) return;

    const form_mod = b.createModule(.{ .root_source_file = b.path(standard_dir ++ "/riptide_form.zig"), .target = target, .optimize = optimize });
    rstd_mod.addImportToModule(form_mod);
    const zig_mod = b.createModule(.{ .root_source_file = b.path(standard_dir ++ "/_test/window.zig"), .target = target, .optimize = optimize });
    rstd_mod.addImportToModule(zig_mod);
    zig_mod.addImport("riptide_form", form_mod);
    const zig_tests = b.addTest(.{ .name = "standard-zig-test", .root_module = zig_mod });
    step.dependOn(&b.addRunArtifact(zig_tests).step);

    // the image tests, with the resource script that names their images
    const resources: std.Build.Module.RcSourceFile = .{ .file = b.path(standard_dir ++ "/_test/resources.rc") };
    const images_mod = b.createModule(.{ .root_source_file = b.path(standard_dir ++ "/_test/images.zig"), .target = target, .optimize = optimize });
    rstd_mod.addImportToModule(images_mod);
    images_mod.addImport("riptide_form", form_mod);
    images_mod.addWin32ResourceFile(resources);
    const images_tests = b.addTest(.{ .name = "standard-zig-images-test", .root_module = images_mod });
    // a button shows its image beside its text with the common controls 6
    images_tests.win32_manifest = b.path(standard_dir ++ "/app.manifest");
    step.dependOn(&b.addRunArtifact(images_tests).step);

    const c_mod = b.createModule(.{ .target = target, .optimize = optimize, .link_libc = true });
    c_mod.addCSourceFiles(.{
        .root = b.path(standard_dir),
        .files = &.{ "_test/window.c", "riptide_form.c" },
        .flags = c_flags,
    });
    for (c_libraries) |library| c_mod.linkSystemLibrary(library, .{ .use_pkg_config = .no });
    commands.addModule(c_mod);
    const c_tests = b.addExecutable(.{ .name = "standard-c-test", .root_module = c_mod });
    const run_c = b.addRunArtifact(c_tests);
    run_c.expectExitCode(0);
    step.dependOn(&run_c.step);

    const c_images_mod = b.createModule(.{ .target = target, .optimize = optimize, .link_libc = true });
    c_images_mod.addCSourceFiles(.{ .root = b.path(standard_dir), .files = &.{ "_test/images.c", "riptide_form.c" }, .flags = c_flags });
    commands.addModule(c_images_mod);
    c_images_mod.addWin32ResourceFile(resources);
    for (c_libraries) |library| c_images_mod.linkSystemLibrary(library, .{ .use_pkg_config = .no });
    const run_c_images = b.addRunArtifact(b.addExecutable(.{ .name = "standard-c-images-test", .root_module = c_images_mod, .win32_manifest = b.path(standard_dir ++ "/app.manifest") }));
    run_c_images.expectExitCode(0);
    step.dependOn(&run_c_images.step);
}
