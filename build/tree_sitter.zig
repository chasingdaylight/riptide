//! tree-sitter and its C and Zig grammars (build.zig.zon pins them), built
//! from their C sources; their own build scripts are not used

const std = @import("std");

const c_flags: []const []const u8 = &.{"-std=c11"};

/// The module "tree_sitter": Zig's translation of tree-sitter's API and the
/// grammars' entry points (build/tree_sitter.h), with the library linked
pub fn module(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.lang.Optimize) *std.Build.Module {
    const runtime = b.dependency("tree_sitter", .{});
    const lib_mod = b.createModule(.{ .target = target, .optimize = optimize, .link_libc = true });
    lib_mod.addCSourceFile(.{ .file = runtime.path("lib/src/lib.c"), .flags = c_flags });
    lib_mod.addIncludePath(runtime.path("lib/include"));
    lib_mod.addIncludePath(runtime.path("lib/src"));
    // as tree-sitter's own build defines them
    lib_mod.addCMacro("_POSIX_C_SOURCE", "200112L");
    lib_mod.addCMacro("_DEFAULT_SOURCE", "");
    for ([_][]const u8{ "tree_sitter_c", "tree_sitter_zig" }) |name| {
        const grammar = b.dependency(name, .{});
        // neither grammar has an external scanner (src/scanner.c)
        lib_mod.addCSourceFile(.{ .file = grammar.path("src/parser.c"), .flags = c_flags });
    }
    const lib = b.addLibrary(.{ .name = "tree-sitter", .root_module = lib_mod });

    const api = b.addTranslateC(.{ .root_source_file = b.path("build/tree_sitter.h"), .target = target, .optimize = optimize });
    api.addIncludePath(runtime.path("lib/include"));
    const mod = api.createModule();
    mod.linkLibrary(lib);
    return mod;
}
