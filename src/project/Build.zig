//! A run of the project's build: `zig build`, with the step that builds
//! or the one that runs the program, in the project's folder, by a child
//! process on a thread of its own (`Process.zig`). The interface's thread
//! takes its output with `poll` as it comes, and the problems the
//! compilers report in it (`problems.zig`), line by line. The test step
//! runs through Zig's protocols instead (`TestRun.zig`), every test listed
//! in `tests`, and as a plain build where they cannot be spoken.

const std = @import("std");
const sysinfo = @import("builtin");
const configurations = @import("configurations.zig");
const problems = @import("problems.zig");
const test_results = @import("test_results.zig");
const tests_mod = @import("tests.zig");
const Process = @import("Process.zig");
const TestRun = @import("TestRun.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Problem = problems.Problem;

const Build = @This();

/// `list_tests` builds the test step's binaries and lists their tests
/// without running them.
pub const Kind = enum { build, run, @"test", list_tests };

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
/// The run of the tests going on, or the last one, which holds the
/// strings of `tests`.
test_run: ?*TestRun = null,
/// Whether `test_run` goes on.
tests_running: bool = false,
/// The tests the last run of the test step found; in `tests_arena`.
tests: test_results.Results = .{},
tests_arena: std.heap.ArenaAllocator,
/// The changes of `test_run` that `tests` holds.
tests_seen: u64 = 0,
/// Counts the runs of the test step that ended.
tests_ended: u64 = 0,
/// What a run of the tests needs again to run the step as a plain build.
fallback: ?struct { io: Io, argv: []const []const u8, options: Process.Options } = null,

pub fn init(gpa: Allocator) Build {
    return .{ .gpa = gpa, .run_arena = .init(gpa), .arena = .init(gpa), .tests_arena = .init(gpa) };
}

pub fn deinit(self: *Build) void {
    if (self.process) |p| p.finish();
    if (self.test_run) |r| r.finish();
    self.tests_arena.deinit();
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
    if (kind == .@"test" or kind == .list_tests) try out.appendSlice(arena, &.{ "--summary", "all" });
    return out.items;
}

/// Starts `zig build STEP` with the configuration `config` in `root`,
/// ending a run that is going on and forgetting what it wrote. The test
/// step runs through the protocols (`TestRun`), only the tests `only` names
/// when it names some, the others keeping their results (#341).
pub fn start(self: *Build, io: Io, kind: Kind, zig: []const u8, step: []const u8, config: ?configurations.Configuration, root: []const u8, options: Process.Options, only: ?[]const TestRun.Pick) (Allocator.Error || std.Thread.SpawnError)!void {
    if (self.process) |p| p.finish();
    self.process = null;
    try self.endTests();
    self.fallback = null;
    self.clear();
    self.end = null;
    _ = self.run_arena.reset(.retain_capacity);
    const a = self.run_arena.allocator();
    self.kind = kind;
    self.root = try a.dupe(u8, root);
    self.argv = try args(a, kind, zig, step, config);
    var o = options;
    o.cwd = root;
    if (kind != .@"test" and kind != .list_tests) {
        self.process = try Process.start(self.gpa, io, self.argv, o);
        return;
    }
    self.fallback = .{ .io = io, .argv = self.argv, .options = o };
    var protocol: std.ArrayList([]const u8) = .empty;
    try protocol.appendSlice(a, &.{ try a.dupe(u8, zig), "build", "--listen=-", "--cache-dir", ".zig-cache" });
    if (config) |c| try protocol.appendSlice(a, try configurations.args(a, c, false));
    self.argv = protocol.items;
    // the run copies the results it keeps before they are let go of
    self.test_run = try TestRun.start(self.gpa, io, .{ .argv = self.argv, .root = root, .step = step, .mode = if (kind == .list_tests) .list else .run, .process = o, .only = only, .previous = self.tests });
    _ = self.tests_arena.reset(.retain_capacity);
    self.tests = .{};
    self.tests_seen = 0;
    self.tests_running = true;
}

/// Lets go of the last run of the tests, stopping it if it goes on, its
/// results kept.
fn endTests(self: *Build) Allocator.Error!void {
    const r = self.test_run orelse return;
    r.stop();
    var fresh: std.heap.ArenaAllocator = .init(self.gpa);
    errdefer fresh.deinit();
    const kept = try test_results.dupe(fresh.allocator(), try r.snapshot(fresh.allocator()));
    r.finish();
    self.test_run = null;
    self.tests_running = false;
    self.tests_arena.deinit();
    self.tests_arena = fresh;
    self.tests = kept;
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
    return self.process != null or self.tests_running;
}

/// Asks the run to stop; `poll` sees it end.
pub fn stop(self: *Build) void {
    if (self.process) |p| p.stop();
    if (self.tests_running) if (self.test_run) |r| r.stop();
}

/// Takes what the run wrote since the last call into `output` and its
/// problems into `found`; true when anything came or the run ended.
pub fn poll(self: *Build) Allocator.Error!bool {
    if (self.tests_running) return self.pollTests();
    const p = self.process orelse return false;
    const before = self.output.items.len;
    const end = try p.take(self.gpa, &self.output);
    try self.parseLines(end != null);
    if (end) |e| {
        self.end = e;
        p.finish();
        self.process = null;
        if (self.kind == .@"test" or self.kind == .list_tests) {
            // the step run as a plain build: the summary's counts
            _ = self.tests_arena.reset(.retain_capacity);
            const ta = self.tests_arena.allocator();
            self.tests = try test_results.fromSummary(ta, try tests_mod.parse(ta, self.output.items, self.root));
            self.tests_ended += 1;
        }
        return true;
    }
    return self.output.items.len != before;
}

/// The problems of the lines not yet read, whole lines only until the run
/// ends.
fn parseLines(self: *Build, ended: bool) Allocator.Error!void {
    const text = self.output.items;
    const upto = if (ended) text.len else if (std.mem.findScalarLast(u8, text[self.parsed..], '\n')) |i| self.parsed + i + 1 else self.parsed;
    try problems.parse(self.arena.allocator(), text[self.parsed..upto], self.root, &self.found);
    self.parsed = upto;
}

fn pollTests(self: *Build) Allocator.Error!bool {
    // zwanzig-disable-next-line optional-unwrap -- a run of the tests goes on, so it is there
    const r = self.test_run.?;
    const before = self.output.items.len;
    const end = try r.takeLog(self.gpa, &self.output);
    try self.parseLines(end != null);
    const changes = r.changeCount();
    const changed = changes != self.tests_seen;
    if (changed) {
        _ = self.tests_arena.reset(.retain_capacity);
        self.tests = try r.snapshot(self.tests_arena.allocator());
        self.tests_seen = changes;
    }
    const e = end orelse return changed or self.output.items.len != before;
    if (r.outcomeOf() == .unsupported) if (self.fallback) |f| {
        // the step as a plain build, its summary read at the end
        try self.output.print(self.gpa, "The build does not speak the protocol of Zig {s}: the step runs as a plain build\n", .{sysinfo.zig_version_string});
        try self.endTests();
        self.argv = f.argv;
        self.process = Process.start(self.gpa, f.io, f.argv, f.options) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {
                self.end = .killed;
                return true;
            },
        };
        return true;
    };
    try self.endTests();
    self.end = e;
    self.tests_ended += 1;
    return true;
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
