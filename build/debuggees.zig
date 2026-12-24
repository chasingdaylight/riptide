//! The programs the engine's tests debug (`src/debug/engine/_test`):
//! console programs in C and Zig, compiled for x86_64-windows in Debug
//! with LLD, so that a PDB lies beside each; the tests start them without
//! a window in a job.

const std = @import("std");

const CompileCommands = @import("compile_commands.zig");

const Program = struct { name: []const u8, src: []const u8 };

const programs = [_]Program{
    .{ .name = "debuggee_c", .src = "src/debug/engine/_test/debuggee.c" },
    .{ .name = "debuggee_zig", .src = "src/debug/engine/_test/debuggee.zig" },
    .{ .name = "debuggee_exceptions", .src = "src/debug/engine/_test/exceptions.c" },
    .{ .name = "waiter", .src = "src/debug/engine/_test/waiter.c" },
};

/// Adds `<name>_exe` and `<name>_src` to the tests' options.
pub fn add(b: *std.Build, options: *std.Build.Step.Options, commands: CompileCommands) void {
    const target = b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = .windows, .abi = .gnu });
    for (programs) |p| {
        const is_zig = std.mem.endsWith(u8, p.src, ".zig");
        const mod = b.createModule(.{
            .root_source_file = if (is_zig) b.path(p.src) else null,
            .target = target,
            .optimize = .debug,
            .link_libc = if (is_zig) null else true,
        });
        if (!is_zig) mod.addCSourceFile(.{ .file = b.path(p.src), .flags = &.{ "-std=c11", "-Wall", "-Wextra", "-Werror" } });
        commands.addModule(mod);
        const exe = b.addExecutable(.{ .name = p.name, .root_module = mod, .use_llvm = true, .use_lld = true });
        options.addOptionPath(b.fmt("{s}_exe", .{p.name}), exe.getEmittedBin());
        options.addOptionPath(b.fmt("{s}_src", .{p.name}), b.path(p.src));
    }
}
