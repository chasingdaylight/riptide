//! tree-sitter and its C, Zig and Markdown grammars (build.zig.zon pins them), built
//! from their C sources; their own build scripts are not used

const std = @import("std");

const CompileCommands = @import("compile_commands.zig");

const c_flags: []const []const u8 = &.{"-std=c11"};

/// The module "tree_sitter": Zig's translation of tree-sitter's API and the
/// grammars' entry points (build/tree_sitter.h), with the library linked
pub fn module(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.lang.Optimize, commands: CompileCommands) *std.Build.Module {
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
    // Markdown is two grammars, its blocks and what a paragraph has
    const markdown = b.dependency("tree_sitter_markdown", .{});
    for ([_][]const u8{ "tree-sitter-markdown", "tree-sitter-markdown-inline" }) |dir| {
        for ([_][]const u8{ "parser.c", "scanner.c" }) |file| lib_mod.addCSourceFile(.{ .file = markdown.path(b.fmt("{s}/src/{s}", .{ dir, file })), .flags = c_flags });
    }
    commands.addModule(lib_mod);
    const lib = b.addLibrary(.{ .name = "tree-sitter", .root_module = lib_mod });

    const api = b.addTranslateC(.{ .root_source_file = b.path("build/tree_sitter.h"), .target = target, .optimize = optimize });
    api.addIncludePath(runtime.path("lib/include"));
    commands.add(.{ .files = &.{api.source}, .flags = c_flags, .include_dirs = api.include_dirs.items });
    const mod = api.createModule();
    mod.linkLibrary(lib);
    return mod;
}

/// The grammars' queries RIPTIDE reads, by the grammar's name and the
/// query's (tree-sitter-c has highlights only; tree-sitter-zig has folds
/// and indents too), and RIPTIDE's own where a grammar has none or needs
/// others, taken from `src/syntax/queries/GRAMMAR/NAME.scm`. A package with
/// two grammars has them in folders of their own.
const queries = [_]struct { grammar: []const u8, name: []const u8, own: bool = false, package: ?[]const u8 = null, dir: []const u8 = "queries" }{
    .{ .grammar = "tree_sitter_c", .name = "highlights" },
    .{ .grammar = "tree_sitter_c", .name = "folds", .own = true },
    .{ .grammar = "tree_sitter_zig", .name = "highlights" },
    .{ .grammar = "tree_sitter_zig", .name = "folds" },
    .{ .grammar = "tree_sitter_zig", .name = "indents" },
    .{ .grammar = "tree_sitter_markdown", .name = "highlights", .dir = "tree-sitter-markdown/queries" },
    .{ .grammar = "tree_sitter_markdown", .name = "folds", .own = true },
    .{ .grammar = "tree_sitter_markdown", .name = "injections", .own = true },
    .{ .grammar = "tree_sitter_markdown_inline", .name = "highlights", .package = "tree_sitter_markdown", .dir = "tree-sitter-markdown-inline/queries" },
};

/// The module "tree_sitter_queries": each query of `queries` as a string,
/// `tree_sitter_zig_folds` and the like, taken from the packages as they are
/// or from RIPTIDE's own.
pub fn queriesModule(b: *std.Build) *std.Build.Module {
    const wf = b.addWriteFiles();
    var source: []const u8 = "";
    for (queries) |q| {
        const file = b.fmt("{s}_{s}.scm", .{ q.grammar, q.name });
        const path = if (q.own)
            b.path(b.fmt("src/syntax/queries/{s}/{s}.scm", .{ q.grammar, q.name }))
        else
            b.dependency(q.package orelse q.grammar, .{}).path(b.fmt("{s}/{s}.scm", .{ q.dir, q.name }));
        _ = wf.addCopyFile(path, file);
        source = b.fmt("{s}pub const {s}_{s} = @embedFile(\"{s}\");\n", .{ source, q.grammar, q.name, file });
    }
    const root = wf.add("queries.zig", source);
    return b.createModule(.{ .root_source_file = root });
}
