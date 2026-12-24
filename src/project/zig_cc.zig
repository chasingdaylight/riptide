//! Commands of `zig cc` and `zig c++` as clangd understands them (#470):
//! what Zig is asked for a command's target and header folders, its answer,
//! and the command as one of Clang's, which names them.
//! cspell:ignore mcpu nostd nostdlibinc isysroot

const std = @import("std");
const CompileCommands = @import("CompileCommands.zig");

const Allocator = std.mem.Allocator;
const path = std.Io.Dir.path;

/// Whether `args` run `zig cc` or `zig c++`.
pub fn isZigCc(args: []const []const u8) bool {
    if (args.len < 2 or !std.ascii.eqlIgnoreCase(path.stem(args[0]), "zig")) return false;
    return std.mem.eql(u8, args[1], "cc") or std.mem.eql(u8, args[1], "c++");
}

/// The arguments after the program that ask Zig what `args` compile with:
/// the command's own that decide it, and `-E -v`. Commands with equal ones
/// have one answer.
pub fn question(arena: Allocator, args: []const []const u8) Allocator.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    try out.append(arena, args[1]);
    var cpp = std.mem.eql(u8, args[1], "c++");
    var i: usize = 2;
    while (i < args.len) : (i += 1) {
        const n = targetWords(args[i..]);
        if (n != 0) {
            try out.appendSlice(arena, args[i..][0..n]);
            i += n - 1;
        } else if (std.mem.startsWith(u8, args[i], "-nostd") or std.mem.startsWith(u8, args[i], "--sysroot=")) {
            try out.append(arena, args[i]);
        } else if ((std.mem.eql(u8, args[i], "--sysroot") or std.mem.eql(u8, args[i], "-isysroot")) and i + 1 < args.len) {
            try out.appendSlice(arena, args[i..][0..2]);
            i += 1;
        } else {
            const ext = path.extension(args[i]);
            for ([_][]const u8{ ".cpp", ".cc", ".cxx", ".c++" }) |e| {
                if (!std.mem.startsWith(u8, args[i], "-") and std.ascii.eqlIgnoreCase(ext, e)) cpp = true;
            }
        }
    }
    try out.appendSlice(arena, &.{ "-E", "-v", "-x", if (cpp) "c++" else "c", "-" });
    return out.items;
}

/// How many of the first of `args` choose the target or its processor as
/// Zig names them; 0 for none.
fn targetWords(args: []const []const u8) usize {
    if (std.mem.eql(u8, args[0], "-target")) return @min(2, args.len);
    for ([_][]const u8{ "--target=", "-mcpu=" }) |p| if (std.mem.startsWith(u8, args[0], p)) return 1;
    return 0;
}

/// What Zig compiles a command with.
pub const Answer = struct {
    /// The target as Clang names it.
    triple: []const u8,
    /// The folders searched for headers, in order.
    dirs: []const []const u8,
    /// The macros Zig defines itself, for its C library's version and its
    /// C++ library.
    defines: []const []const u8 = &.{},
};

/// The answer in what `zig cc -E -v` wrote; null where it has none.
pub fn answer(arena: Allocator, output: []const u8) Allocator.Error!?Answer {
    var triple: []const u8 = "";
    var dirs: std.ArrayList([]const u8) = .empty;
    var defines: std.ArrayList([]const u8) = .empty;
    var listing = false;
    var ended = false;
    var lines = std.mem.splitScalar(u8, output, '\n');
    while (lines.next()) |l| {
        const line = std.mem.trimEnd(u8, l, "\r");
        if (std.mem.cutPrefix(u8, line, "Target: ")) |t| {
            if (triple.len == 0) triple = t;
        } else if (std.mem.find(u8, line, " -cc1 ") != null and std.mem.startsWith(u8, line, " ")) {
            // the command Clang's driver made of it
            const words = try CompileCommands.split(arena, line);
            for (words, 0..) |w, i| {
                if (i != 0 and std.mem.eql(u8, words[i - 1], "-D")) try defines.append(arena, w);
            }
        } else if (std.mem.startsWith(u8, line, "#include <...>")) {
            listing = true;
        } else if (std.mem.startsWith(u8, line, "End of search list")) {
            ended = listing;
            break;
        } else if (listing) try dirs.append(arena, std.mem.trim(u8, line, " "));
    }
    if (triple.len == 0 or !ended) return null;
    return .{ .triple = triple, .dirs = dirs.items, .defines = defines.items };
}

/// `args`, a command of `zig cc`'s, as Clang's with the target, headers
/// and macros of `a`. `clangs` is the place among them of Clang's own headers,
/// which clangd has for itself: those before it come before clangd's (the
/// C++ library's), those after it after.
pub fn asClang(arena: Allocator, args: []const []const u8, a: Answer, clangs: usize) Allocator.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    try out.append(arena, if (std.mem.eql(u8, args[1], "c++")) "clang++" else "clang");
    try out.append(arena, try arena.print("--target={s}", .{a.triple}));
    // no other headers of the system's
    try out.append(arena, "-nostdlibinc");
    for (a.dirs, 0..) |d, i| {
        if (i != clangs) try out.appendSlice(arena, &.{ if (i < clangs) "-isystem" else "-idirafter", d });
    }
    // before the command's own, which may define them otherwise
    for (a.defines) |d| try out.append(arena, try arena.print("-D{s}", .{d}));
    var i: usize = 2;
    while (i < args.len) {
        const n = targetWords(args[i..]);
        if (n == 0) try out.append(arena, args[i]);
        i += @max(n, 1);
    }
    return out.items;
}

/// `entries` as the text of a `compile_commands.json`.
pub fn write(arena: Allocator, entries: []const CompileCommands.Entry) Allocator.Error![]const u8 {
    const Out = struct { directory: []const u8, file: []const u8, arguments: []const []const u8 };
    const out = try arena.alloc(Out, entries.len);
    for (entries, out) |e, *o| o.* = .{ .directory = e.directory, .file = e.file, .arguments = e.args };
    return arena.print("{f}\n", .{std.json.fmt(out, .{ .whitespace = .indent_1 })});
}
