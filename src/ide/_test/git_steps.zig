//! What the Git view's tests share: a repository opened with its view
//! shown, commands run and waited for, and one with a remote.

const std = @import("std");
const frame_test = @import("frame.zig");
const git_repo = @import("../../project/_test/git_repo.zig");
const git_view = @import("../git_view.zig");
const view_tabs = @import("../view_tabs.zig");

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;

/// Steps until an action after the first `done` ended and the status was
/// read after it.
pub fn wait(f: *Fixture, done: u64) !void {
    const w = &f.frame.git_writes;
    const g = &f.frame.git;
    for (0..2000) |_| {
        try f.step();
        if (w.done > done and !w.busy() and !g.refresh and g.query == null and g.state == .read) return;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    std.debug.print("status: {s}\n", .{f.frame.status});
    return error.TestTimedOut;
}

pub fn run(f: *Fixture, name: []const u8, string: []const u8) !void {
    const done = f.frame.git_writes.done;
    try f.frame.queue.push(name, .{ .string = string });
    try wait(f, done);
}

/// Opens the repository at `root` with the Git view shown and its status read.
pub fn open(f: *Fixture, root: []const u8) !void {
    f.frame.io = testing.io;
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    _ = try view_tabs.show(&f.frame, git_view.name);
    for (0..2000) |_| {
        try f.step();
        if (f.frame.git.reads >= 1 and f.frame.git.query == null) break;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    } else return error.TestTimedOut;
    // the repository is the test's own, not the one around it
    try testing.expect(std.ascii.eqlIgnoreCase(f.frame.git.top.items, root));
}

/// A repository `work` whose `main`, with `a.txt`, is pushed to
/// `remote.git` beside it, and a clone of that, `other`, for what someone
/// else does.
pub const Remote = struct {
    base: []const u8,
    root: []const u8,
    remote: []const u8,
    other: []const u8,

    pub fn init(io: Io, a: std.mem.Allocator, tmp: *testing.TmpDir) !Remote {
        const base = try Io.Dir.cwd().realPathFileAlloc(io, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}), a);
        const r: Remote = .{
            .base = base,
            .root = try Io.Dir.path.join(a, &.{ base, "work" }),
            .remote = try Io.Dir.path.join(a, &.{ base, "remote.git" }),
            .other = try Io.Dir.path.join(a, &.{ base, "other" }),
        };
        try tmp.dir.createDirPath(io, "work");
        try tmp.dir.createDirPath(io, "remote.git");
        var work = try tmp.dir.openDir(io, "work", .{});
        defer work.close(io);
        try git_repo.git(io, r.remote, &.{ "init", "-q", "--bare" });
        try git_repo.init(io, work, r.root, &.{.{ "a.txt", "one\n" }});
        try git_repo.configure(io, r.root);
        try git_repo.git(io, r.root, &.{ "config", "pull.rebase", "false" });
        try git_repo.git(io, r.root, &.{ "remote", "add", "origin", r.remote });
        try git_repo.git(io, r.root, &.{ "push", "-q", "-u", "origin", "HEAD" });
        try git_repo.git(io, base, &.{ "clone", "-q", r.remote, "other" });
        return r;
    }
};
