//! The examples: forms with a program in each language around them

const std = @import("std");

const rstd = @import("rstd");

const CompileCommands = @import("compile_commands.zig");

/// The standard files that RIPTIDE writes into a project, which the examples use as a project would
const standard_dir = "src/code/standard";
const example_dir = "examples/hello";
const c_files = [_][]const u8{ "main.c", "hello.form.c", "clear.form.c" };
const c_flags: []const []const u8 = &.{ "-std=c11", "-Wall", "-Wextra", "-Werror", "-DUNICODE", "-D_UNICODE" };

/// Adds the step "examples", which builds each example as a Windows
/// program, with the standard files beside its own as in a project
pub fn add(b: *std.Build, optimize: std.lang.Optimize, commands: CompileCommands) !void {
    const step = b.step("examples", "Build the example programs: zig-out/examples");
    const target = b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = .windows });
    const dest: std.Build.Step.InstallArtifact.Options = .{ .dest_dir = .{ .override = .{ .custom = "examples" } } };

    const files = b.addWriteFiles();
    _ = files.addCopyDirectory(b.path(example_dir), "", .{});
    for ([_][]const u8{ "riptide_form.zig", "riptide_form.h", "riptide_form.c" }) |name| {
        _ = files.addCopyFile(b.path(b.pathJoin(&.{ standard_dir, name })), name);
    }
    const dir = files.getDirectory();

    const c_mod = b.createModule(.{ .target = target, .optimize = optimize, .link_libc = true });
    c_mod.addCSourceFiles(.{
        .root = dir,
        .files = &(c_files ++ .{"riptide_form.c"}),
        .flags = c_flags,
    });
    // the files that are edited, not the copies: the standard ones are in a folder of their own
    for (c_files) |file| commands.add(.{ .files = &.{b.path(b.pathJoin(&.{ example_dir, file }))}, .flags = c_flags, .include_dirs = &.{.{ .path = b.path(standard_dir) }} });
    c_mod.addIncludePath(dir);
    // the resource script RIPTIDE writes of the forms' icons (`riptide resources`)
    c_mod.addWin32ResourceFile(.{ .file = dir.path(b, "resources.rc") });
    c_mod.linkSystemLibrary("user32", .{ .use_pkg_config = .no });
    c_mod.linkSystemLibrary("gdi32", .{ .use_pkg_config = .no });
    c_mod.linkSystemLibrary("comctl32", .{ .use_pkg_config = .no });
    // the manifest `riptide init` writes into a project that has none
    const manifest = b.path(standard_dir ++ "/app.manifest");
    const c_exe = b.addExecutable(.{ .name = "hello-c", .root_module = c_mod, .win32_manifest = manifest });
    c_exe.subsystem = .windows;
    step.dependOn(&b.addInstallArtifact(c_exe, dest).step);

    const zig_mod = b.createModule(.{ .root_source_file = dir.path(b, "main.zig"), .target = target, .optimize = optimize });
    // rstd, which the standard Zig file takes its Win32 from, as a project does
    const rstd_mod = try rstd.buildutils.addRstd(b, target, null, false, .{ .optimize = optimize, .blas_cores = .none });
    rstd_mod.addImportToModule(zig_mod);
    zig_mod.addWin32ResourceFile(.{ .file = dir.path(b, "resources.rc") });
    const zig_exe = b.addExecutable(.{ .name = "hello-zig", .root_module = zig_mod, .win32_manifest = manifest });
    zig_exe.subsystem = .windows;
    step.dependOn(&b.addInstallArtifact(zig_exe, dest).step);
}
