//! A run of the project's tests through Zig's protocols (#336), on a thread
//! of its own. `zig build --listen=-` gives the build's configuration, from
//! which the test binaries of the test step are found (`test_plan.zig`),
//! and builds them alone; then each binary is run with `--listen=-` and
//! asked for its tests and to run them one at a time, as the build runner
//! runs them (`lib/compiler/Maker/Step/Run.zig` of Zig 0.17.1), so that
//! every test is known with how it ended, its time and what it wrote. A
//! binary that ends while a test runs is started again for the tests after
//! it, and so is one whose test runs past the time limit `--test-timeout`
//! gives (#341). Each binary runs as its run step starts it, with its
//! arguments, folder and environment (`test_launch.zig`), and is given the
//! cache folder, the seed and the folders of its DLLs (`test_dlls.zig`) as
//! the build gives them. Each process is
//! a `Process`, in the window's job. The thread shares
//! `results`, `log` and `end` under `mutex`; the interface takes them with
//! `snapshot` and `takeLog`.

// cspell:ignore Uncancelable

const std = @import("std");
const results_mod = @import("test_results.zig");
const binary = @import("test_run/binary.zig");
const configure = @import("test_run/configure.zig");
const test_launch = @import("test_launch.zig");
const test_plan = @import("test_plan.zig");
const Process = @import("Process.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Test = results_mod.Test;
const Binary = results_mod.Binary;

const TestRun = @This();

pub const Mode = enum {
    /// Builds the binaries and runs every test.
    run,
    /// Builds the binaries and lists their tests without running them.
    list,
};

pub const Options = struct {
    /// `zig build --listen=-` and what the build is given besides (`args`).
    argv: []const []const u8,
    root: []const u8,
    /// The top-level step whose tests run.
    step: []const u8,
    mode: Mode = .run,
    /// The window's wake and job, for the processes and the results.
    process: Process.Options = .{},
    /// The tests to run, null for all; the others keep their results in
    /// `previous` (#341).
    only: ?[]const Pick = null,
    previous: results_mod.Results = .{},
};

/// A test to run, by its binary's name and its own; every test of the
/// binary when `name` is empty.
pub const Pick = struct { binary: []const u8, name: []const u8 = "" };

/// How the run ended, beyond `Process.End`.
pub const Outcome = enum {
    /// Every binary ran; `failed` says whether a test failed.
    done,
    /// The build's protocol is not the one this reads: run the step as a
    /// plain build instead.
    unsupported,
};

gpa: Allocator,
io: Io,
options: Options,
/// Holds the options' copies, and the strings of `results`, which stay
/// while the run lives. Only the run's thread allocates from it.
arena: std.heap.ArenaAllocator,
thread: std.Thread = undefined,
stop_asked: std.atomic.Value(bool) = .init(false),
/// Each test's time limit, from `--test-timeout` in `argv`; null for none.
limit_ns: ?u64 = null,
/// What the binaries are given with `--seed`: the one `argv` gives, or a
/// random one for each run, as the build's.
seed: u32 = 0,
/// The binaries the configuration names, as `binaries`; the run's thread's.
plan: []const test_plan.Binary = &.{},
/// The paths of the DLLs the build made, by their generated files; in
/// `arena`, under `mutex`.
dll_paths: std.AutoHashMapUnmanaged(u32, []const u8) = .empty,
mutex: Io.Mutex = .init,
/// Signaled when a process wrote or ended, and when the run is to stop.
ready: Io.Condition = .init,
/// Set by the processes' wake; under `mutex`.
pending: bool = false,
/// Under `mutex`.
binaries: std.ArrayList(Binary) = .empty,
tests: std.ArrayList(Test) = .empty,
/// What the Output view shows of the run, not yet taken; under `mutex`.
log: std.ArrayList(u8) = .empty,
end: ?Process.End = null,
outcome: Outcome = .done,
/// Counts the changes to the results, for the interface to see one.
changes: u64 = 0,
/// The tests that failed so far in this run, as the log says; under `mutex`.
failures: u32 = 0,

/// Starts the run on a thread of its own; it copies what it is given.
pub fn start(gpa: Allocator, io: Io, options: Options) (Allocator.Error || std.Thread.SpawnError)!*TestRun {
    const self = try gpa.create(TestRun);
    errdefer gpa.destroy(self);
    self.* = .{ .gpa = gpa, .io = io, .options = options, .arena = .init(gpa) };
    errdefer self.arena.deinit();
    const a = self.arena.allocator();
    self.options.root = try a.dupe(u8, options.root);
    self.options.step = try a.dupe(u8, options.step);
    const argv = try a.alloc([]const u8, options.argv.len);
    for (options.argv, argv) |s, *d| d.* = try a.dupe(u8, s);
    self.options.argv = argv;
    self.options.previous = .{};
    if (options.only) |only| {
        const picks = try a.alloc(Pick, only.len);
        for (only, picks) |p, *d| d.* = .{ .binary = try a.dupe(u8, p.binary), .name = try a.dupe(u8, p.name) };
        self.options.only = picks;
        self.options.previous = try results_mod.dupe(a, options.previous);
    }
    self.limit_ns = test_launch.timeout(argv);
    self.seed = test_launch.seed(argv) orelse seed: {
        var s: u32 = undefined;
        io.random(std.mem.asBytes(&s));
        break :seed s;
    };
    self.thread = try std.Thread.spawn(.{}, run, .{self});
    return self;
}

/// Asks the run to stop; `finish` waits for it.
pub fn stop(self: *TestRun) void {
    self.stop_asked.store(true, .release);
    self.mutex.lockUncancelable(self.io);
    self.ready.broadcast(self.io);
    self.mutex.unlock(self.io);
}

/// Stops the run if it goes on, waits for its thread and frees it.
pub fn finish(self: *TestRun) void {
    self.stop();
    self.thread.join();
    const gpa = self.gpa;
    self.binaries.deinit(gpa);
    self.tests.deinit(gpa);
    self.log.deinit(gpa);
    self.arena.deinit();
    gpa.destroy(self);
}

/// The results so far, copied into `arena`; their strings are the run's,
/// and stay while it lives.
pub fn snapshot(self: *TestRun, arena: Allocator) Allocator.Error!results_mod.Results {
    self.mutex.lockUncancelable(self.io);
    defer self.mutex.unlock(self.io);
    return .{ .binaries = try arena.dupe(Binary, self.binaries.items), .tests = try arena.dupe(Test, self.tests.items) };
}

/// The count of changes to the results so far.
pub fn changeCount(self: *TestRun) u64 {
    self.mutex.lockUncancelable(self.io);
    defer self.mutex.unlock(self.io);
    return self.changes;
}

/// Moves the log written since the last call to the end of `out`; how the
/// run ended, null while it goes on.
pub fn takeLog(self: *TestRun, gpa: Allocator, out: *std.ArrayList(u8)) Allocator.Error!?Process.End {
    self.mutex.lockUncancelable(self.io);
    defer self.mutex.unlock(self.io);
    try out.appendSlice(gpa, self.log.items);
    self.log.clearRetainingCapacity();
    return self.end;
}

/// How the run ended, once it has.
pub fn outcomeOf(self: *TestRun) Outcome {
    self.mutex.lockUncancelable(self.io);
    defer self.mutex.unlock(self.io);
    return self.outcome;
}

fn run(self: *TestRun) void {
    const end: Process.End = self.runAll() catch |err| switch (err) {
        error.OutOfMemory => .killed,
    };
    self.mutex.lockUncancelable(self.io);
    self.end = end;
    self.changes += 1;
    self.mutex.unlock(self.io);
    self.callWake();
}

pub fn callWake(self: *TestRun) void {
    if (self.options.process.wake) |w| w.func(w.ctx);
}

/// The processes' wake: the run's thread looks at them again.
pub fn processWoke(ctx: ?*anyopaque) void {
    const self: *TestRun = @ptrCast(@alignCast(ctx orelse return));
    self.mutex.lockUncancelable(self.io);
    self.pending = true;
    self.ready.signal(self.io);
    self.mutex.unlock(self.io);
}

/// Waits until a process wrote or ended, or the run is to stop; false when
/// `deadline` came first.
pub fn waitPending(self: *TestRun, deadline: ?Io.Clock.Timestamp) bool {
    self.mutex.lockUncancelable(self.io);
    defer self.mutex.unlock(self.io);
    while (!self.pending and !self.stopping()) {
        const d = deadline orelse {
            self.ready.waitUncancelable(self.io, &self.mutex);
            continue;
        };
        self.ready.waitTimeout(self.io, &self.mutex, .{ .deadline = d }) catch |err| switch (err) {
            error.Timeout => return false,
            // the run's thread is not a task that is canceled
            error.Canceled => {},
        };
    }
    self.pending = false;
    return true;
}

pub fn stopping(self: *TestRun) bool {
    return self.stop_asked.load(.acquire);
}

/// Appends `fmt` to the log and wakes the interface.
pub fn note(self: *TestRun, comptime fmt: []const u8, args: anytype) Allocator.Error!void {
    self.mutex.lockUncancelable(self.io);
    defer self.mutex.unlock(self.io);
    try self.log.print(self.gpa, fmt, args);
}

/// Starts `argv` in the project's folder, or as `launch` says, reading its
/// standard error apart.
pub fn startProcess(self: *TestRun, argv: []const []const u8, launch: test_launch.Launch) (Allocator.Error || std.Thread.SpawnError)!*Process {
    var o = self.options.process;
    o.cwd = self.cwdOf(launch);
    if (launch.env) |env| o.env = env;
    o.wake = .{ .ctx = self, .func = processWoke };
    o.input = true;
    o.split_errors = true;
    return Process.start(self.gpa, self.io, argv, o);
}

/// The folder a process runs in: the project's, or the one `launch` names.
pub fn cwdOf(self: *const TestRun, launch: test_launch.Launch) []const u8 {
    return if (launch.cwd.len == 0) self.options.root else launch.cwd;
}

fn runAll(self: *TestRun) Allocator.Error!Process.End {
    const built = (try configure.build(self, self.options.argv)) orelse return if (self.stopping()) .stopped else .{ .exited = 1 };
    if (built == .unsupported) {
        self.mutex.lockUncancelable(self.io);
        self.outcome = .unsupported;
        self.mutex.unlock(self.io);
        return .{ .exited = 1 };
    }
    for (0..self.binaries.items.len) |i| {
        if (self.stopping()) return .stopped;
        if (self.binaries.items[i].state != .built) continue;
        try binary.runBinary(self, @intCast(i));
    }
    return self.ended();
}

/// How a run that went to its end ended: well unless a test failed or a
/// binary was not built or did not start.
fn ended(self: *TestRun) Process.End {
    if (self.stopping()) return .stopped;
    self.mutex.lockUncancelable(self.io);
    defer self.mutex.unlock(self.io);
    for (self.binaries.items) |b| if (b.state == .not_built or b.state == .not_started) return .{ .exited = 1 };
    for (self.tests.items) |t| if (t.failed()) return .{ .exited = 1 };
    return .{ .exited = 0 };
}

pub fn setBinaryState(self: *TestRun, b: u32, state: Binary.State) void {
    self.mutex.lockUncancelable(self.io);
    self.binaries.items[b].state = state;
    self.changes += 1;
    self.mutex.unlock(self.io);
    self.callWake();
}
