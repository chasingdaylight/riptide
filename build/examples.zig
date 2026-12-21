//! The examples: forms with a program in each language around them

const std = @import("std");

/// Adds the step "examples", which builds each example as a Windows program
/// from the generated code kept beside its form
pub fn add(b: *std.Build, optimize: std.lang.Optimize) void {
    const step = b.step("examples", "Build the example programs: zig-out/examples");
    const target = b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = .windows });
    const dest: std.Build.Step.InstallArtifact.Options = .{ .dest_dir = .{ .override = .{ .custom = "examples" } } };

    const c_mod = b.createModule(.{ .target = target, .optimize = optimize, .link_libc = true });
    c_mod.addCSourceFiles(.{
        .root = b.path("examples/hello"),
        .files = &.{ "main.c", "hello.gen.c" },
        .flags = &.{ "-std=c11", "-Wall", "-Wextra", "-Werror", "-DUNICODE", "-D_UNICODE" },
    });
    c_mod.linkSystemLibrary("user32", .{});
    c_mod.linkSystemLibrary("gdi32", .{});
    const c_exe = b.addExecutable(.{ .name = "hello-c", .root_module = c_mod, .win32_manifest = b.path("examples/app.manifest") });
    c_exe.subsystem = .windows;
    step.dependOn(&b.addInstallArtifact(c_exe, dest).step);

    const zig_mod = b.createModule(.{ .root_source_file = b.path("examples/hello/main.zig"), .target = target, .optimize = optimize });
    const zig_exe = b.addExecutable(.{ .name = "hello-zig", .root_module = zig_mod, .win32_manifest = b.path("examples/app.manifest") });
    zig_exe.subsystem = .windows;
    step.dependOn(&b.addInstallArtifact(zig_exe, dest).step);
}
