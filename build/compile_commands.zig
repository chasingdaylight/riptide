//! The step "compile-commands", part of the default build: writes
//! `compile_commands.json` at the repository's top, from which clangd knows
//! how the build compiles each C file.

const std = @import("std");

const LazyPath = std.Build.LazyPath;
const Module = std.Build.Module;

const CompileCommands = @This();

/// The target of every entry, RIPTIDE's own
const triple = "x86_64-windows-gnu";

b: *std.Build,
run: *std.Build.Step.Run,

/// C files that are compiled alike.
pub const Sources = struct {
    files: []const LazyPath,
    flags: []const []const u8,
    /// Macros as a module keeps them (`-DNAME=VALUE`)
    macros: []const []const u8 = &.{},
    include_dirs: []const Module.IncludeDir = &.{},
};

/// The step, with no files yet; a file added twice keeps its first entry.
pub fn init(b: *std.Build) CompileCommands {
    const mod = b.createModule(.{ .root_source_file = b.path("build/write_compile_commands.zig"), .target = b.graph.host, .optimize = .debug });
    // for the name of the file
    mod.addImport("CompileCommands", b.createModule(.{ .root_source_file = b.path("src/project/CompileCommands.zig") }));
    const run = b.addRunArtifact(b.addExecutable(.{ .name = "write-compile-commands", .root_module = mod }));
    // it writes beside the sources, and only what has changed
    run.has_side_effects = true;
    run.addDirectoryArg2(b.path(""), .{ .make_absolute = true });

    // the folders of the headers that Zig compiles C for Windows with
    const libc = b.addSystemCommand(&.{ b.graph.zig_exe, "libc", "-includes", "-target", triple });
    run.addFileArg2(libc.captureStdOut(.{}), .{});

    b.step("compile-commands", "Write compile_commands.json, for clangd").dependOn(&run.step);
    b.getInstallStep().dependOn(&run.step);
    return .{ .b = b, .run = run };
}

pub fn add(self: CompileCommands, sources: Sources) void {
    const run = self.run;
    run.addArg("--flags");
    run.addArg("--target=" ++ triple);
    run.addArgs(sources.flags);
    run.addArgs(sources.macros);
    for (sources.include_dirs) |dir| switch (dir) {
        .path => |p| run.addDirectoryArg2(p, .{ .prefix = "-I", .make_absolute = true }),
        // the build uses no other kind
        else => @panic("compile_commands.zig: an include path of a kind it does not write"),
    };
    run.addArg("--files");
    for (sources.files) |file| run.addFileArg2(file, .{ .make_absolute = true });
}

/// Adds the C files of `mod`, with its include paths and macros.
pub fn addModule(self: CompileCommands, mod: *const Module) void {
    for (mod.link_objects.items) |object| switch (object) {
        .c_source_file => |c| self.add(.{ .files = &.{c.file}, .flags = c.flags, .macros = mod.c_macros.items, .include_dirs = mod.include_dirs.items }),
        .c_source_files => |c| {
            const files = self.b.graph.alloc(LazyPath, c.files.len);
            for (files, c.files) |*file, name| file.* = c.root.path(self.b, name);
            self.add(.{ .files = files, .flags = c.flags, .macros = mod.c_macros.items, .include_dirs = mod.include_dirs.items });
        },
        else => {},
    };
}
