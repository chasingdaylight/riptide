//! A git repository a test makes in a temporary folder of its own, with
//! git's settings given on each command so that the user's configuration
//! counts for nothing that matters: no hooks, no signing, a fixed author.

const std = @import("std");

const Io = std.Io;
const testing = std.testing;

/// Settings given before each command.
const settings = [_][]const u8{
    "-c", "user.name=Test",          "-c", "user.email=test@example.com",
    "-c", "commit.gpgsign=false",    "-c", "core.hooksPath=no-hooks",
    "-c", "init.defaultBranch=main", "-c", "core.autocrlf=false",
};

/// Runs `git` with `args` in `root`; skips the test where no git runs.
pub fn git(io: Io, root: []const u8, args: []const []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    _ = try output(io, arena.allocator(), root, args);
}

/// As `git`; what it writes to standard output, in `arena`.
pub fn output(io: Io, arena: std.mem.Allocator, root: []const u8, args: []const []const u8) ![]const u8 {
    const r = try result(io, arena, root, args);
    if (succeeded(r)) return r.stdout;
    std.debug.print("git {s} failed: {s}\n", .{ args[0], r.stderr });
    return error.TestUnexpectedResult;
}

/// Runs `git` with `args` in `root`, which is to fail: a merge that stops
/// at a conflict.
pub fn fails(io: Io, root: []const u8, args: []const []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expect(!succeeded(try result(io, arena.allocator(), root, args)));
}

fn result(io: Io, arena: std.mem.Allocator, root: []const u8, args: []const []const u8) !std.process.RunResult {
    const argv = try std.mem.concat(arena, []const u8, &.{ &.{"git"}, &settings, args });
    return std.process.run(arena, io, .{ .argv = argv, .cwd = .{ .path = root } }) catch |err| switch (err) {
        error.FileNotFound => return error.SkipZigTest,
        else => return err,
    };
}

fn succeeded(r: std.process.RunResult) bool {
    return switch (r.term) {
        .exited => |code| code == 0,
        else => false,
    };
}

/// Makes a repository in `root`, with `files` committed.
pub fn init(io: Io, dir: Io.Dir, root: []const u8, files: []const [2][]const u8) !void {
    try git(io, root, &.{ "init", "-q" });
    for (files) |f| try dir.writeFile(io, .{ .sub_path = f[0], .data = f[1] });
    try git(io, root, &.{ "add", "-A" });
    try git(io, root, &.{ "commit", "-q", "-m", "first" });
}

/// Gives the repository at `root` the settings of `settings` as its own,
/// for commands a test does not run itself (the Git view's commits).
pub fn configure(io: Io, root: []const u8) !void {
    var i: usize = 1;
    while (i < settings.len) : (i += 2) {
        const kv = settings[i];
        const eq = std.mem.findScalar(u8, kv, '=') orelse continue;
        try git(io, root, &.{ "config", kv[0..eq], kv[eq + 1 ..] });
    }
}
