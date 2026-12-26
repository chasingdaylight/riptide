//! The programs the engine's tests debug (`src/debug/engine/_test`):
//! console programs in C and Zig, compiled for x86_64-windows or x86, with
//! LLD, which writes a PDB beside each; those built with DWARF have
//! none of the program in theirs. The tests start them without a window in a job.

const std = @import("std");

const CompileCommands = @import("compile_commands.zig");

const Program = struct {
    name: []const u8,
    src: []const u8,
    /// A second C file of the program.
    other: ?[]const u8 = null,
    /// The version of DWARF in the image, null for a PDB alone.
    dwarf: ?enum { v4, v5 } = null,
    optimize: std.builtin.Optimize = .debug,
    arch: std.Target.Cpu.Arch = .x86_64,
    frame_pointer: bool = true,
    /// Links C++'s library.
    cpp_library: bool = false,
};

const programs = [_]Program{
    .{ .name = "debuggee_c", .src = "src/debug/engine/_test/debuggee.c" },
    .{ .name = "debuggee_x86", .src = "src/debug/engine/_test/debuggee.c", .arch = .x86 },
    .{ .name = "debuggee_zig", .src = "src/debug/engine/_test/debuggee.zig" },
    .{ .name = "debuggee_exceptions", .src = "src/debug/engine/_test/exceptions.c" },
    .{ .name = "debuggee_dwarf4", .src = "src/debug/engine/_test/debuggee.c", .dwarf = .v4 },
    .{ .name = "debuggee_dwarf5", .src = "src/debug/engine/_test/debuggee.c", .dwarf = .v5 },
    .{ .name = "debuggee_x86_dwarf", .src = "src/debug/engine/_test/debuggee.c", .dwarf = .v4, .arch = .x86 },
    .{ .name = "debuggee_zig_dwarf", .src = "src/debug/engine/_test/debuggee.zig", .dwarf = .v4 },
    .{ .name = "entry_pdb", .src = "src/debug/engine/_test/entry_values.c", .optimize = .fast },
    .{ .name = "entry_dwarf", .src = "src/debug/engine/_test/entry_values.c", .dwarf = .v4, .optimize = .fast },
    .{ .name = "conditions", .src = "src/debug/engine/_test/conditions.c", .other = "src/debug/engine/_test/conditions_other.c" },
    .{ .name = "conditions_dwarf", .src = "src/debug/engine/_test/conditions.c", .other = "src/debug/engine/_test/conditions_other.c", .dwarf = .v4 },
    .{ .name = "environment", .src = "src/debug/engine/_test/environment.c" },
    .{ .name = "exports", .src = "src/debug/engine/_test/exports.c" },
    .{ .name = "frames", .src = "src/debug/engine/_test/frames.c", .optimize = .fast, .arch = .x86, .frame_pointer = false },
    .{ .name = "frames_dwarf", .src = "src/debug/engine/_test/frames.c", .dwarf = .v5, .optimize = .fast, .arch = .x86, .frame_pointer = false },
    .{ .name = "interleaved", .src = "src/debug/engine/_test/interleaved.c" },
    .{ .name = "leave_frame", .src = "src/debug/engine/_test/leave_frame.c" },
    .{ .name = "leave_frame_dwarf", .src = "src/debug/engine/_test/leave_frame.c", .dwarf = .v5 },
    .{ .name = "leave_frame_x86", .src = "src/debug/engine/_test/leave_frame.c", .arch = .x86 },
    .{ .name = "leave_frame_x86_dwarf", .src = "src/debug/engine/_test/leave_frame.c", .dwarf = .v4, .arch = .x86 },
    .{ .name = "library", .src = "src/debug/engine/_test/library.cpp" },
    .{ .name = "libcxx", .src = "src/debug/engine/_test/libcxx.cpp", .cpp_library = true },
    .{ .name = "libcxx_dwarf", .src = "src/debug/engine/_test/libcxx.cpp", .cpp_library = true, .dwarf = .v5 },
    .{ .name = "libcxx_x86", .src = "src/debug/engine/_test/libcxx.cpp", .cpp_library = true, .arch = .x86 },
    .{ .name = "gnu_cxx", .src = "src/debug/engine/_test/gnu_cxx.cpp" },
    .{ .name = "gnu_cxx_dwarf", .src = "src/debug/engine/_test/gnu_cxx.cpp", .dwarf = .v5 },
    .{ .name = "parts", .src = "src/debug/engine/_test/parts.c", .optimize = .fast },
    .{ .name = "parts_dwarf", .src = "src/debug/engine/_test/parts.c", .dwarf = .v5, .optimize = .fast },
    .{ .name = "parts_x86", .src = "src/debug/engine/_test/parts.c", .optimize = .fast, .arch = .x86 },
    .{ .name = "parts_x86_dwarf", .src = "src/debug/engine/_test/parts.c", .dwarf = .v5, .optimize = .fast, .arch = .x86 },
    .{ .name = "returned", .src = "src/debug/engine/_test/returned.c" },
    .{ .name = "returned_cpp", .src = "src/debug/engine/_test/returned.cpp" },
    .{ .name = "returned_dwarf", .src = "src/debug/engine/_test/returned.c", .dwarf = .v5 },
    .{ .name = "returned_fast", .src = "src/debug/engine/_test/returned.c", .optimize = .fast },
    .{ .name = "returned_x86", .src = "src/debug/engine/_test/returned.c", .arch = .x86 },
    .{ .name = "returned_x86_dwarf", .src = "src/debug/engine/_test/returned.c", .dwarf = .v4, .arch = .x86 },
    .{ .name = "returned_x86_fast", .src = "src/debug/engine/_test/returned.c", .optimize = .fast, .arch = .x86 },
    .{ .name = "returned_zig", .src = "src/debug/engine/_test/returned_program.zig" },
    .{ .name = "step_past", .src = "src/debug/engine/_test/step_past.c" },
    .{ .name = "step_past_cpp", .src = "src/debug/engine/_test/step_past.cpp" },
    .{ .name = "step_targets", .src = "src/debug/engine/_test/step_targets.c" },
    .{ .name = "step_targets_dwarf", .src = "src/debug/engine/_test/step_targets.c", .dwarf = .v5 },
    .{ .name = "step_targets_x86", .src = "src/debug/engine/_test/step_targets.c", .arch = .x86 },
    .{ .name = "thrown", .src = "src/debug/engine/_test/thrown.cpp", .cpp_library = true },
    .{ .name = "thrown_x86", .src = "src/debug/engine/_test/thrown.cpp", .cpp_library = true, .arch = .x86 },
    .{ .name = "throws", .src = "src/debug/engine/_test/throws.c" },
    .{ .name = "two_writers", .src = "src/debug/engine/_test/two_writers.c" },
    .{ .name = "waiter", .src = "src/debug/engine/_test/waiter.c" },
};

/// Adds `<name>_exe` and `<name>_src` to the tests' options.
pub fn add(b: *std.Build, options: *std.Build.Step.Options, commands: CompileCommands) void {
    const target = targetOf(b, .x86_64);
    for (programs) |p| {
        const is_zig = std.mem.endsWith(u8, p.src, ".zig");
        const mod = b.createModule(.{
            .root_source_file = if (is_zig) b.path(p.src) else null,
            .target = targetOf(b, p.arch),
            .optimize = p.optimize,
            .strip = false,
            .omit_frame_pointer = if (p.frame_pointer) null else true,
            .link_libc = if (is_zig) null else true,
            // cspell:ignore libcpp
            .link_libcpp = if (p.cpp_library) true else null,
            .dwarf_format = if (p.dwarf != null) .@"32" else null,
        });
        const is_cpp = std.mem.endsWith(u8, p.src, ".cpp");
        const warn = [_][]const u8{ if (is_cpp) "-std=c++20" else "-std=c11", "-Wall", "-Wextra", "-Werror" };
        const flags: []const []const u8 = if (p.dwarf) |v| switch (v) {
            .v4 => &(warn ++ .{"-gdwarf-4"}),
            .v5 => &(warn ++ .{"-gdwarf-5"}),
        } else &warn;
        if (!is_zig) mod.addCSourceFile(.{ .file = b.path(p.src), .flags = flags });
        if (p.other) |other| mod.addCSourceFile(.{ .file = b.path(other), .flags = flags });
        // the same source again says nothing more to clangd
        if (p.dwarf == null and p.arch == .x86_64) commands.addModule(mod);
        const exe = b.addExecutable(.{ .name = p.name, .root_module = mod, .use_llvm = true, .use_lld = true });
        options.addOptionPath(b.fmt("{s}_exe", .{p.name}), exe.getEmittedBin());
        options.addOptionPath(b.fmt("{s}_src", .{p.name}), b.path(p.src));
    }
    // the guest that `guest.zig` runs behind a gdb server, where a kernel is
    const guest = b.createModule(.{
        .target = b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = .freestanding, .abi = .none }),
        .optimize = .debug,
        .strip = false,
        .unwind_tables = .none,
        .omit_frame_pointer = false,
        .red_zone = false,
        .sanitize_c = .off,
        .code_model = .kernel,
    });
    guest.addCSourceFile(.{ .file = b.path("src/debug/engine/_test/guest.c"), .flags = &.{ "-std=gnu11", "-Wall", "-Wextra", "-Werror", "-gdwarf-5" } });
    commands.addModule(guest);
    const kernel = b.addExecutable(.{ .name = "guest", .root_module = guest, .use_llvm = true, .use_lld = true });
    kernel.image_base = 0xffff_ffff_8010_0000;
    options.addOptionPath("guest_elf", kernel.getEmittedBin());
    options.addOptionPath("guest_src", b.path("src/debug/engine/_test/guest.c"));
    // the DLL `exports.c` loads, stripped so that it has no PDB
    const mod = b.createModule(.{ .target = target, .optimize = .debug, .strip = true, .link_libc = true });
    mod.addCSourceFile(.{ .file = b.path("src/debug/engine/_test/exports_dll.c"), .flags = &.{ "-std=c11", "-Wall", "-Wextra", "-Werror" } });
    commands.addModule(mod);
    const dll = b.addLibrary(.{ .name = "exports_dll", .linkage = .dynamic, .root_module = mod, .use_llvm = true, .use_lld = true });
    options.addOptionPath("exports_dll", dll.getEmittedBin());
}

fn targetOf(b: *std.Build, arch: std.Target.Cpu.Arch) std.Build.ResolvedTarget {
    return b.resolveTargetQuery(.{ .cpu_arch = arch, .os_tag = .windows, .abi = .gnu });
}
