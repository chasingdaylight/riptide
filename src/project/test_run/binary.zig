//! The tests of one binary of a run (#336), run with `--listen=-` and asked
//! for one test at a time, as Zig's build runner asks; the binary is
//! started again after a test that ended it or ran past the time limit.
//! It runs as its run step starts it (`test_launch.zig`), with the cache
//! folder and the seed the build gives a test runner.

const std = @import("std");
const sysinfo = @import("builtin");
const results_mod = @import("../test_results.zig");
const zig_protocol = @import("../zig_protocol.zig");
const Channel = @import("Channel.zig");
const picks = @import("picks.zig");
const test_launch = @import("../test_launch.zig");
const TestRun = @import("../TestRun.zig");
const Process = @import("../Process.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;

/// Runs binary `b`'s tests, or lists them, starting it again after a test
/// it ran in ended it or ran past the time limit.
pub fn runBinary(run: *TestRun, b: u32) Allocator.Error!void {
    const launch = run.plan[b].launch;
    if (launch.unresolved) |why| {
        try run.note("{s} is not run here: {s}; run the step as a build instead\n", .{ run.binaries.items[b].name, why });
        return run.setBinaryState(b, .not_started);
    }
    const a = run.arena.allocator();
    // as the build gives a test runner
    const cache = try Io.Dir.path.join(a, &.{ run.options.root, test_launch.cache_dir });
    const argv = try std.mem.concat(a, []const u8, &.{ &.{run.binaries.items[b].path}, launch.args, &.{
        try a.print("--cache-dir={s}", .{cache}),
        try a.print("--seed=0x{x}", .{run.seed}),
        "--listen=-",
    } });
    var started = launch;
    started.env = try envOf(run, b, launch);
    run.setBinaryState(b, .running);
    defer run.setBinaryState(b, if (run.binaries.items[b].state == .running) .ran else run.binaries.items[b].state);
    const failures = failureCount(run);
    try runTests(run, b, argv, started);
    // as the build writes a failed step's command, which has the seed
    if (failureCount(run) != failures) {
        try run.note("failed command: {f}\n", .{std.zig.SubprocessCommand{ .argv = argv, .cwd = run.cwdOf(launch) }});
    }
}

/// The environment binary `b` runs in: as `launch` says, with the folders
/// of the DLLs of the build it links after its `PATH`, as the build puts
/// them on Windows.
fn envOf(run: *TestRun, b: u32, launch: test_launch.Launch) Allocator.Error!?[]const Process.Variable {
    if (sysinfo.os.tag != .windows) return launch.env;
    const a = run.arena.allocator();
    var dirs: std.ArrayList(u8) = .empty;
    run.mutex.lockUncancelable(run.io);
    for (run.plan[b].dlls) |d| {
        const dir = Io.Dir.path.dirname(run.dll_paths.get(d.bin) orelse continue) orelse continue;
        try dirs.print(a, ";{s}", .{dir});
    }
    run.mutex.unlock(run.io);
    if (dirs.items.len == 0) return launch.env;
    var map: std.process.Environ.Map = if (launch.env == null)
        (std.process.Environ{ .block = .global }).createMap(a) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return launch.env,
        }
    else
        .init(a);
    if (launch.env) |env| for (env) |v| try map.put(v.name, v.value);
    const path = if (map.get("PATH")) |p| try std.mem.concat(a, u8, &.{ p, dirs.items }) else dirs.items[1..];
    try map.put("PATH", path);
    const vars = try a.alloc(Process.Variable, map.count());
    for (map.keys(), map.values(), vars) |k, v, *d| d.* = .{ .name = k, .value = v };
    return vars;
}

fn failureCount(run: *TestRun) u32 {
    run.mutex.lockUncancelable(run.io);
    defer run.mutex.unlock(run.io);
    return run.failures;
}

/// Runs the tests `argv` starts, or lists them.
fn runTests(run: *TestRun, b: u32, argv: []const []const u8, launch: test_launch.Launch) Allocator.Error!void {
    const path = argv[0];
    // the tests' indices in `tests`, once listed
    var first: ?usize = null;
    var count: u32 = 0;
    // which of them run (`picks.zig`)
    var want: []bool = &.{};
    var next_index: u32 = 0;
    while (!run.stopping()) {
        const process = run.startProcess(argv, launch) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return run.setBinaryState(b, .not_started),
        };
        var ch: Channel = .{ .process = process };
        defer ch.deinit(run.gpa);
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(run.gpa);
        if (first == null) {
            try zig_protocol.write(run.gpa, &out, .query_test_metadata, "");
        } else try requestNext(run, &out, &next_index, want);
        try ch.send(out.items);
        var active: ?u32 = null;
        var started: Io.Clock.Timestamp = .now(run.io, .awake);
        while (try ch.next(run)) |m| {
            out.clearRetainingCapacity();
            switch (m.tag) {
                .test_metadata => {
                    const names = zig_protocol.testNames(run.arena.allocator(), m.body) catch return run.setBinaryState(b, .not_started);
                    want = try run.arena.allocator().alloc(bool, names.len);
                    first = try addTests(run, b, names, want);
                    count = @intCast(names.len);
                    if (run.options.mode == .list) {
                        try zig_protocol.write(run.gpa, &out, .exit, "");
                    } else try requestNext(run, &out, &next_index, want);
                    try ch.send(out.items);
                },
                .test_started => {
                    // what it writes is taken with its results, and what the one
                    // before wrote alone after its own
                    if (ch.late) |li| try closeTest(run, li);
                    ch.late = null;
                    active = next_index - 1;
                    started = .now(run.io, .awake);
                    if (run.limit_ns) |ns| {
                        ch.deadline = started.addDuration(.{ .raw = .fromNanoseconds(ns), .clock = .awake });
                    }
                    // zwanzig-disable-next-line optional-unwrap -- tests are run only once listed
                    setTest(run, first.? + next_index - 1, .{ .status = .running });
                },
                .test_results => {
                    const r = zig_protocol.testResult(m.body) catch return run.setBinaryState(b, .not_started);
                    if (r.index >= count) return run.setBinaryState(b, .not_started);
                    const ns = elapsed(started, .now(run.io, .awake));
                    // zwanzig-disable-next-line optional-unwrap -- results come only once listed
                    const ti = first.? + r.index;
                    testEnded(run, ti, switch (r.status) {
                        .pass => .pass,
                        .fail => .fail,
                        .skip => .skip,
                    }, r.leaks, r.log_errors, ns);
                    try ch.process.takeErrors(run.gpa, &ch.errors);
                    try testOutput(run, ti, ch.errors.items);
                    ch.errors.clearRetainingCapacity();
                    ch.late = ti;
                    active = null;
                    ch.deadline = null;
                    try requestNext(run, &out, &next_index, want);
                    try ch.send(out.items);
                },
                else => {},
            }
        }
        try ch.process.takeErrors(run.gpa, &ch.errors);
        if (ch.late) |li| {
            try appendOutput(run, li, ch.errors.items);
            ch.errors.clearRetainingCapacity();
            try closeTest(run, li);
        }
        if (run.stopping()) {
            if (active) |i| if (first) |f| setTest(run, f + i, .{ .status = .stopped });
            return;
        }
        const i = active orelse {
            // it ended between tests: done, or broken before listing them
            if (first == null) {
                try run.note("{s} ended without listing its tests\n{s}", .{ path, ch.errors.items });
                return run.setBinaryState(b, .not_started);
            }
            return;
        };
        // zwanzig-disable-next-line optional-unwrap -- a test was active, so they were listed
        testEnded(run, first.? + i, if (ch.timed_out) .timeout else .crash, 0, 0, elapsed(started, .now(run.io, .awake)));
        // zwanzig-disable-next-line optional-unwrap -- as above
        try testOutput(run, first.? + i, ch.errors.items);
        // zwanzig-disable-next-line optional-unwrap -- as above
        try closeTest(run, first.? + i);
        skipUnwanted(&next_index, want);
        if (next_index >= count) return;
    }
}

/// Appends the request for the next test to run, or to exit after the last.
fn requestNext(run: *TestRun, out: *std.ArrayList(u8), next_index: *u32, want: []const bool) Allocator.Error!void {
    skipUnwanted(next_index, want);
    if (next_index.* >= want.len) return zig_protocol.write(run.gpa, out, .exit, "");
    try zig_protocol.writeRunTest(run.gpa, out, next_index.*);
    next_index.* += 1;
}

/// Moves `next_index` past the tests that do not run.
fn skipUnwanted(next_index: *u32, want: []const bool) void {
    while (next_index.* < want.len and !want[next_index.*]) next_index.* += 1;
}

fn elapsed(from: Io.Clock.Timestamp, to: Io.Clock.Timestamp) u64 {
    const ns = from.durationTo(to).raw.nanoseconds;
    return if (ns < 0) 0 else @intCast(ns);
}

/// Lists binary `b`'s tests, not run, and sets in `want` which are to run;
/// the others keep their results from the run before. The index of the first.
fn addTests(run: *TestRun, b: u32, names: []const []const u8, want: []bool) Allocator.Error!usize {
    run.mutex.lockUncancelable(run.io);
    defer run.mutex.unlock(run.io);
    const first = run.tests.items.len;
    const bin = run.binaries.items[b].name;
    for (names, want) |n, *w| {
        w.* = run.options.mode == .list or picks.testOf(run, bin, n);
        try run.tests.append(run.gpa, if (w.*) .{ .binary = b, .name = n } else picks.previousTest(run, b, bin, n));
    }
    run.changes += 1;
    return first;
}

const TestChange = struct { status: results_mod.Status };

fn setTest(run: *TestRun, i: usize, change: TestChange) void {
    run.mutex.lockUncancelable(run.io);
    run.tests.items[i].status = change.status;
    run.changes += 1;
    run.mutex.unlock(run.io);
    run.callWake();
}

/// Takes how test `i` ended; its output comes with `testOutput`.
fn testEnded(run: *TestRun, i: usize, status: results_mod.Status, leaks: u32, log_errors: u32, ns: u64) void {
    run.mutex.lockUncancelable(run.io);
    const t = &run.tests.items[i];
    t.* = .{ .binary = t.binary, .name = t.name, .status = status, .leaks = leaks, .log_errors = log_errors, .ns = ns };
    run.changes += 1;
    run.mutex.unlock(run.io);
    run.callWake();
}

/// Takes what test `i` wrote.
fn testOutput(run: *TestRun, i: usize, output: []const u8) Allocator.Error!void {
    const a = run.arena.allocator();
    const kept = try a.dupe(u8, std.mem.trim(u8, output, "\r\n"));
    const place = try results_mod.placeIn(a, kept, run.options.root);
    run.mutex.lockUncancelable(run.io);
    const t = &run.tests.items[i];
    t.output = kept;
    t.place = place;
    run.changes += 1;
    run.mutex.unlock(run.io);
    run.callWake();
}

/// Adds to what test `i` wrote what came after its results.
pub fn appendOutput(run: *TestRun, i: usize, more: []const u8) Allocator.Error!void {
    if (std.mem.trim(u8, more, "\r\n").len == 0) return;
    const before = run.tests.items[i].output;
    const both = try std.mem.concat(run.gpa, u8, &.{ before, if (before.len == 0) "" else "\n", more });
    defer run.gpa.free(both);
    try testOutput(run, i, both);
}

/// Writes test `i` to the log as the build writes a failure, once all it
/// wrote has come.
fn closeTest(run: *TestRun, i: usize) Allocator.Error!void {
    run.mutex.lockUncancelable(run.io);
    defer run.mutex.unlock(run.io);
    const t = run.tests.items[i];
    if (!t.failed()) return;
    run.failures += 1;
    const what = switch (t.status) {
        .crash => "crashed",
        .timeout => "timed out",
        .fail => "failed",
        else => if (t.leaks != 0) "leaked" else "logged errors",
    };
    try run.log.print(run.gpa, "error: '{s}' {s}:\n", .{ t.name, what });
    var lines = std.mem.splitScalar(u8, t.output, '\n');
    while (lines.next()) |l| try run.log.print(run.gpa, "       {s}\n", .{std.mem.trimEnd(u8, l, "\r")});
}
