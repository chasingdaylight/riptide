//! A run of the project's build: `zig build`, with the step that builds
//! or the one that runs the program, in the project's folder, by a child
//! process on a thread of its own (`Process.zig`). The interface's thread
//! takes its output with `poll` as it comes, and the problems the
//! compilers report in it (`problems.zig`), line by line.

const std = @import("std");
const configurations = @import("configurations.zig");
const problems = @import("problems.zig");
const Process = @import("Process.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Problem = problems.Problem;

const Build = @This();

pub const Kind = enum { build, run, @"test" };

gpa: Allocator,
process: ?*Process = null,
kind: Kind = .build,
/// The command line, in `run_arena`.
argv: []const []const u8 = &.{},
/// Everything the run wrote, standard output and error together.
output: std.ArrayList(u8) = .empty,
/// Where in `output` the lines not yet read for problems begin.
parsed: usize = 0,
/// How the last run ended; null while one runs or before the first.
end: ?Process.End = null,
/// Holds `argv` and `root`.
run_arena: std.heap.ArenaAllocator,
/// Holds the problems' strings.
arena: std.heap.ArenaAllocator,
root: []const u8 = "",
found: std.ArrayList(Problem) = .empty,
/// Counts the runs started and the clears, for a view of the output to
/// see that it begins again.
runs: u64 = 0,

pub fn init(gpa: Allocator) Build {
    return .{ .gpa = gpa, .run_arena = .init(gpa), .arena = .init(gpa) };
}

pub fn deinit(self: *Build) void {
    if (self.process) |p| p.finish();
    self.output.deinit(self.gpa);
    self.arena.deinit();
    self.run_arena.deinit();
}

/// The command line of a run: `zig build`, then `step` if one is given,
/// then what the configuration `config` adds (`configurations.args`).
pub fn args(arena: Allocator, kind: Kind, zig: []const u8, step: []const u8, config: ?configurations.Configuration) Allocator.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    try out.appendSlice(arena, &.{ try arena.dupe(u8, zig), "build" });
    if (step.len != 0) try out.append(arena, try arena.dupe(u8, step));
    if (config) |c| try out.appendSlice(arena, try configurations.args(arena, c, kind == .run));
    // each test run's counts, for `tests.parse`
    if (kind == .@"test") try out.appendSlice(arena, &.{ "--summary", "all" });
    return out.items;
}

/// Starts `zig build STEP` with the configuration `config` in `root`,
/// ending a run that is going on and forgetting what it wrote.
pub fn start(self: *Build, io: Io, kind: Kind, zig: []const u8, step: []const u8, config: ?configurations.Configuration, root: []const u8, options: Process.Options) (Allocator.Error || std.Thread.SpawnError)!void {
    if (self.process) |p| p.finish();
    self.process = null;
    self.clear();
    self.end = null;
    _ = self.run_arena.reset(.retain_capacity);
    const a = self.run_arena.allocator();
    self.kind = kind;
    self.root = try a.dupe(u8, root);
    self.argv = try args(a, kind, zig, step, config);
    var o = options;
    o.cwd = root;
    self.process = try Process.start(self.gpa, io, self.argv, o);
}

/// Forgets the output and the problems so far.
pub fn clear(self: *Build) void {
    self.output.clearRetainingCapacity();
    self.parsed = 0;
    self.found = .empty;
    _ = self.arena.reset(.retain_capacity);
    self.runs += 1;
}

/// Whether a run is going on.
pub fn running(self: *const Build) bool {
    return self.process != null;
}

/// Asks the run to stop; `poll` sees it end.
pub fn stop(self: *Build) void {
    if (self.process) |p| p.stop();
}

/// Takes what the run wrote since the last call into `output` and its
/// problems into `found`; true when anything came or the run ended.
pub fn poll(self: *Build) Allocator.Error!bool {
    const p = self.process orelse return false;
    const before = self.output.items.len;
    const end = try p.take(self.gpa, &self.output);
    const text = self.output.items;
    // whole lines only, until the run ends
    const upto = if (end != null) text.len else if (std.mem.findScalarLast(u8, text[self.parsed..], '\n')) |i| self.parsed + i + 1 else self.parsed;
    try problems.parse(self.arena.allocator(), text[self.parsed..upto], self.root, &self.found);
    self.parsed = upto;
    if (end) |e| {
        self.end = e;
        p.finish();
        self.process = null;
        return true;
    }
    return text.len != before;
}

/// The problems found so far.
pub fn problemsFound(self: *const Build) []const Problem {
    return self.found.items;
}

/// Whether the last run ended well.
pub fn succeeded(self: *const Build) bool {
    const e = self.end orelse return false;
    return switch (e) {
        .exited => |code| code == 0,
        .killed, .stopped, .failed => false,
    };
}
