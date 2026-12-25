//! One git command run for a folder (#296): the `git` program on `PATH` as
//! a `Process`, with no window, told to take no optional lock so that
//! reading writes nothing to the repository, and to write paths as they
//! are; its output kept until it ends. The Git view's changes run so too
//! (#384).

const std = @import("std");
const Process = @import("../Process.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;

const Query = @This();

pub const Outcome = union(enum) {
    /// Its standard output.
    done: []const u8,
    /// git ran and failed: what it wrote to standard error.
    failed: []const u8,
    /// No git could be started.
    no_git,
};

gpa: Allocator,
process: *Process,
output: std.ArrayList(u8) = .empty,
errors: std.ArrayList(u8) = .empty,
end: ?Process.End = null,
/// Whether an exit code of 1 is a result, as `diff --no-index` gives it
/// where the files differ.
differs_ok: bool = false,

/// The arguments before a command's own.
pub fn prefix(arena: Allocator, folder: []const u8) Allocator.Error![]const []const u8 {
    return arena.dupe([]const u8, &.{ "git", "--no-optional-locks", "-c", "core.quotepath=off", "-C", folder });
}

/// Runs `git` with `args` in `folder`, which is absolute.
pub fn start(gpa: Allocator, io: Io, folder: []const u8, args: []const []const u8, options: Process.Options) (Allocator.Error || std.Thread.SpawnError)!Query {
    return startFed(gpa, io, folder, args, null, options);
}

/// Runs `git` with `args` in `folder`, which is absolute, with `input`, if
/// given, as its standard input (`blame --contents -`).
pub fn startFed(gpa: Allocator, io: Io, folder: []const u8, args: []const []const u8, input: ?[]const u8, options: Process.Options) (Allocator.Error || std.Thread.SpawnError)!Query {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const argv = try std.mem.concat(arena.allocator(), []const u8, &.{ try prefix(arena.allocator(), folder), args });
    var o = options;
    o.split_errors = true;
    o.input = input != null;
    const process = try Process.start(gpa, io, argv, o);
    errdefer process.finish();
    if (input) |bytes| {
        try process.write(bytes);
        process.closeInput();
    }
    return .{ .gpa = gpa, .process = process };
}

/// Takes what came; how it ended, once it has, its output kept in the
/// query until `deinit`.
pub fn poll(self: *Query) Allocator.Error!?Outcome {
    if (self.end == null) {
        try self.process.takeErrors(self.gpa, &self.errors);
        self.end = try self.process.take(self.gpa, &self.output);
        if (self.end != null) try self.process.takeErrors(self.gpa, &self.errors);
    }
    const e = self.end orelse return null;
    return switch (e) {
        .exited => |code| if (code == 0 or (code == 1 and self.differs_ok)) .{ .done = self.output.items } else .{ .failed = self.errors.items },
        .failed => .no_git,
        .killed, .stopped => .{ .failed = self.errors.items },
    };
}

/// Stops it if it runs, and frees it.
pub fn deinit(self: *Query) void {
    self.process.finish();
    self.output.deinit(self.gpa);
    self.errors.deinit(self.gpa);
}
