//! The split build (`-Dhot-reload`, #785): riptide.exe without the
//! interface, the interface as riptide-ui.dll, which the running window goes
//! over to anew each time `zig build interface` writes one, and the C
//! libraries as riptide-c.dll, which is loaded once and used by both.

const std = @import("std");

const Module = std.Build.Module;

pub fn enabled(b: *std.Build) bool {
    return b.option(bool, "hot-reload", "Build the interface as a DLL that the running window loads anew after each build of it (default: off)") orelse false;
}

/// Moves the libraries that `modules` link into riptide-c.dll, which they
/// link instead.
pub fn moveLibraries(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.lang.Optimize, modules: []const *Module) void {
    const root = b.createModule(.{ .target = target, .optimize = optimize, .link_libc = true });
    // a copy, whose path changes with what is in it: the step does not see a change of the file itself
    const exports = b.addWriteFiles().addCopyFile(b.path("build/hot_reload.def"), "hot_reload.def");
    const lib = b.addLibrary(.{ .name = "riptide-c", .root_module = root, .linkage = .dynamic, .win32_module_definition = exports });
    for (modules) |m| {
        for (m.link_objects.items) |object| switch (object) {
            .other_step => |step| root.linkLibrary(step),
            else => {},
        };
        m.link_objects.clearRetainingCapacity();
        m.linkLibrary(lib);
    }
    b.installArtifact(lib);
}

/// The interface's DLL of `module`, beside the program, and the step
/// `interface` that builds it alone.
pub fn addInterface(b: *std.Build, module: *Module) void {
    const lib = b.addLibrary(.{ .name = "riptide-ui", .root_module = module, .linkage = .dynamic });
    const install = b.addInstallArtifact(lib, .{});
    b.getInstallStep().dependOn(&install.step);
    b.step("interface", "Build and install the interface's DLL alone, for the running window to load (with -Dhot-reload)").dependOn(&install.step);
}
