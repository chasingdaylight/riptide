//! Static analysis beside the compilers' diagnostics (#37): the commands of
//! the four checks and the problems their output reports. Zig's are
//! `zig ast-check`, given a file's text on standard input, and a check
//! build, `zig build` of the project's check step; C's are clang-tidy and
//! Clang's static analyzer, which clang-tidy runs as its `clang-analyzer-*`
//! checks, both in one run. Each is on by default (emanspeaks, 2026-12-22)
//! and turned off in the project's settings.

const std = @import("std");
const problems = @import("problems.zig");

const Allocator = std.mem.Allocator;
const Problem = problems.Problem;

pub const Check = enum { ast_check, check_build, clang_tidy, clang_analyzer };

/// The checks that are on.
pub const Enabled = std.EnumSet(Check);

/// The name a check's problems are shown with.
pub fn sourceName(check: Check) []const u8 {
    return switch (check) {
        .ast_check => "ast-check",
        .check_build => "check build",
        .clang_tidy, .clang_analyzer => "clang-tidy",
    };
}

/// The step a check build makes, where the setting names none.
pub const default_check_step = "check";
/// The clang-tidy run, where the setting names none.
pub const default_clang_tidy = "clang-tidy";

/// `zig ast-check` of standard input.
pub fn astCheckArgs(arena: Allocator, zig: []const u8) Allocator.Error![]const []const u8 {
    return arena.dupe([]const u8, &.{ zig, "ast-check", "--color", "off" });
}

/// `zig build` of `step`, without colors or a summary.
pub fn checkBuildArgs(arena: Allocator, zig: []const u8, step: []const u8) Allocator.Error![]const []const u8 {
    return arena.dupe([]const u8, &.{ zig, "build", step, "--color", "off", "--summary", "none" });
}

/// clang-tidy asked for `file`'s configuration, whose checks `checksOf` reads:
/// its default and those of the project's `.clang-tidy` files.
pub fn tidyConfigArgs(arena: Allocator, program: []const u8, file: []const u8, db_dir: []const u8) Allocator.Error![]const []const u8 {
    var args: std.ArrayList([]const u8) = .empty;
    try args.appendSlice(arena, &.{ program, "--dump-config" });
    try appendFile(arena, &args, file, db_dir);
    return args.items;
}

/// The globs of the checks in `config`, what `tidyConfigArgs` gave, in order;
/// none where it names none.
pub fn checksOf(arena: Allocator, config: []const u8) Allocator.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var lines = std.mem.splitScalar(u8, config, '\n');
    const value = while (lines.next()) |line| {
        if (std.mem.startsWith(u8, line, "Checks:")) break line["Checks:".len..];
    } else return out.items;
    // the lines of a block are in quotes on one, with `\n` between them
    const text = try std.mem.replaceOwned(u8, arena, std.mem.trim(u8, value, " \r'\""), "\\n", ",");
    var globs = std.mem.splitScalar(u8, text, ',');
    while (globs.next()) |g| {
        const glob = std.mem.trim(u8, g, " \t");
        if (glob.len != 0) try out.append(arena, glob);
    }
    return out.items;
}

const analyzer_checks = "clang-analyzer-*";

/// Whether `glob`, without its `-`, can name one of the analyzer's checks.
fn namesAnalyzer(glob: []const u8) bool {
    const fixed = glob[0 .. std.mem.findScalar(u8, glob, '*') orelse glob.len];
    const prefix = analyzer_checks[0 .. analyzer_checks.len - 1];
    return if (fixed.len < glob.len) std.mem.startsWith(u8, prefix, fixed) or std.mem.startsWith(u8, fixed, prefix) else std.mem.startsWith(u8, glob, prefix);
}

/// The globs that turn the analyzer's checks on, but those that `own`, the
/// configuration's, turns off (#853); `own`'s alone where it turns some on.
/// What comes before its last `-*` says nothing. With `alone` other checks
/// are not turned on.
fn analyzerGlobs(arena: Allocator, own: []const []const u8, alone: bool) Allocator.Error![]const u8 {
    var start: usize = 0;
    for (own, 1..) |g, i| if (std.mem.eql(u8, g, "-*")) {
        start = i;
    };
    var out: std.ArrayList([]const u8) = .empty;
    var named = false;
    for (own[start..]) |g| {
        const off = g[0] == '-';
        const names = namesAnalyzer(if (off) g[1..] else g);
        if (names and !named) {
            named = true;
            if (off) try out.append(arena, analyzer_checks);
        }
        if (!alone or off) {
            try out.append(arena, g);
        } else if (names) try out.append(arena, if (g[0] == '*') analyzer_checks else g);
    }
    if (!named) try out.append(arena, analyzer_checks);
    return std.mem.join(arena, ",", out.items);
}

/// clang-tidy of `file` with the C checks `enabled` asks for: its own
/// checks (the project's `.clang-tidy`, or clang-tidy's default) with the
/// analyzer's, which its default no longer has, or without them when the
/// analyzer is off, the analyzer's alone when clang-tidy is; none that `own`,
/// the globs of its configuration (`checksOf`), turns off; and never the
/// compiler's warnings (`clang-diagnostic-*`), which the build and the server
/// report. `db_dir` is the folder of the compilation database, or empty for
/// none, when the file is checked with no flags. Null when neither is on.
pub fn tidyArgs(arena: Allocator, program: []const u8, file: []const u8, db_dir: []const u8, enabled: Enabled, own: []const []const u8) Allocator.Error!?[]const []const u8 {
    const tidy = enabled.contains(.clang_tidy);
    const analyzer = enabled.contains(.clang_analyzer);
    if (!tidy and !analyzer) return null;
    var args: std.ArrayList([]const u8) = .empty;
    try args.appendSlice(arena, &.{ program, "--quiet" });
    const checks = if (analyzer) try analyzerGlobs(arena, own, !tidy) else "-clang-analyzer-*";
    try args.append(arena, try arena.print("--checks={s}{s},-clang-diagnostic-*", .{ if (tidy) "" else "-*,", checks }));
    try appendFile(arena, &args, file, db_dir);
    return args.items;
}

/// The arguments naming `file` and its compilation database.
fn appendFile(arena: Allocator, args: *std.ArrayList([]const u8), file: []const u8, db_dir: []const u8) Allocator.Error!void {
    if (db_dir.len != 0) try args.append(arena, try arena.print("-p={s}", .{db_dir}));
    try args.append(arena, file);
    // no database is looked for
    if (db_dir.len == 0) try args.append(arena, "--");
}

/// The problems `output` reports, in `arena`, each with `source`; paths
/// made absolute against `root`, and `<stdin>`'s given as `stdin_path`.
pub fn parse(arena: Allocator, output: []const u8, root: []const u8, stdin_path: []const u8, source: []const u8) Allocator.Error![]const Problem {
    var out: std.ArrayList(Problem) = .empty;
    try problems.parse(arena, output, root, &out);
    var kept: usize = 0;
    for (out.items) |p| {
        var q = p;
        if (std.mem.endsWith(u8, p.path, "<stdin>")) {
            if (stdin_path.len == 0) continue;
            q.path = stdin_path;
        }
        q.source = source;
        out.items[kept] = q;
        kept += 1;
    }
    return out.items[0..kept];
}
