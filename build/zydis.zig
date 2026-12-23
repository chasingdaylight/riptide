//! Zydis, the x64 disassembler (build.zig.zon pins it, and Zycore, whose
//! headers it includes, at the commit Zydis's own wrap file names), built
//! from its C sources without its encoder; its own build scripts are not
//! used (emanspeaks, #230).

const std = @import("std");

const CompileCommands = @import("compile_commands.zig");

const c_flags: []const []const u8 = &.{"-std=c11"};

/// Zydis's sources the decoder and the formatter need, as its
/// CMakeLists.txt lists them.
const sources = [_][]const u8{
    "Decoder.c",      "DecoderData.c",   "Disassembler.c",    "Formatter.c",
    "FormatterATT.c", "FormatterBase.c", "FormatterBuffer.c", "FormatterIntel.c",
    "MetaInfo.c",     "Mnemonic.c",      "Register.c",        "Segment.c",
    "SharedData.c",   "String.c",        "Utils.c",           "Zydis.c",
};

/// The macros its static build defines, and the encoder left out.
const macros = [_][2][]const u8{
    .{ "ZYDIS_STATIC_BUILD", "" },
    .{ "ZYCORE_STATIC_BUILD", "" },
    .{ "ZYDIS_DISABLE_ENCODER", "" },
};

/// The module "zydis": Zig's translation of Zydis's API (build/zydis.h),
/// with the library linked.
pub fn module(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.lang.Optimize, commands: CompileCommands) *std.Build.Module {
    const zydis = b.dependency("zydis", .{});
    const zycore = b.dependency("zycore", .{});
    const lib_mod = b.createModule(.{ .target = target, .optimize = optimize, .link_libc = true });
    for (sources) |s| lib_mod.addCSourceFile(.{ .file = zydis.path(b.fmt("src/{s}", .{s})), .flags = c_flags });
    lib_mod.addIncludePath(zydis.path("include"));
    lib_mod.addIncludePath(zydis.path("src"));
    lib_mod.addIncludePath(zycore.path("include"));
    for (macros) |m| lib_mod.addCMacro(m[0], m[1]);
    commands.addModule(lib_mod);
    const lib = b.addLibrary(.{ .name = "zydis", .root_module = lib_mod });

    const api = b.addTranslateC(.{ .root_source_file = b.path("build/zydis.h"), .target = target, .optimize = optimize });
    api.addIncludePath(zydis.path("include"));
    api.addIncludePath(zycore.path("include"));
    for (macros) |m| api.defineCMacro(m[0], m[1]);
    commands.add(.{ .files = &.{api.source}, .flags = c_flags, .macros = lib_mod.c_macros.items, .include_dirs = api.include_dirs.items });
    const mod = api.createModule();
    mod.linkLibrary(lib);
    return mod;
}
