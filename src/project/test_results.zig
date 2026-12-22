//! What a run of the project's tests found (#336): its test binaries, each
//! of their tests with how it ended, its time and what it wrote, and the
//! counts of the whole run. Filled by `TestRun` through the test runner's
//! protocol, or from the build's summary where that cannot be spoken
//! (`fromSummary`). Plain data.

const std = @import("std");
const locations = @import("locations.zig");
const tests = @import("tests.zig");
const CompileCommands = @import("CompileCommands.zig");

const Allocator = std.mem.Allocator;
const Location = locations.Location;

pub const Status = enum {
    not_run,
    running,
    pass,
    fail,
    skip,
    /// The binary ended while it ran.
    crash,
    /// The run was stopped while it ran.
    stopped,
    /// It ran past the time limit and was ended (#341).
    timeout,
};

pub const Test = struct {
    /// Its binary's index.
    binary: u32,
    /// Its full name, `root.test.adds`.
    name: []const u8,
    status: Status = .not_run,
    leaks: u32 = 0,
    log_errors: u32 = 0,
    /// How long it ran; null when it did not, or the build did not say.
    ns: ?u64 = null,
    /// What it wrote to standard error.
    output: []const u8 = "",
    /// The first place its output names in the project's files, or else
    /// the first place.
    place: ?Location = null,

    /// The name the test was given, after its module's.
    pub fn shortName(self: Test) []const u8 {
        const i = std.mem.find(u8, self.name, ".test.") orelse return self.name;
        return self.name[i + ".test.".len ..];
    }

    /// Whether it counts as failed, as the build counts it.
    pub fn failed(self: Test) bool {
        return switch (self.status) {
            .fail, .crash, .timeout => true,
            .pass => self.leaks != 0 or self.log_errors != 0,
            .not_run, .running, .skip, .stopped => false,
        };
    }
};

pub const Binary = struct {
    pub const State = enum { building, built, not_built, running, ran, not_started };

    /// The step that compiles it, as the build names it.
    name: []const u8,
    state: State = .building,
    /// Where the build put it; empty until it is built.
    path: []const u8 = "",
    /// Whether every test of it is listed; false where the build's summary
    /// gave only counts.
    listed: bool = true,
    /// The summary's counts, where only they are known.
    counts: Counts = .{},
};

pub const Counts = struct {
    pass: u32 = 0,
    fail: u32 = 0,
    skip: u32 = 0,
    crash: u32 = 0,
    timed_out: u32 = 0,
    leaked: u32 = 0,
    not_run: u32 = 0,
    total: u32 = 0,

    pub fn failed(self: Counts) u32 {
        return self.fail + self.crash + self.timed_out + self.leaked;
    }
};

pub const Results = struct {
    binaries: []const Binary = &.{},
    tests: []const Test = &.{},

    /// The counts of every binary's tests.
    pub fn counts(self: Results) Counts {
        var c: Counts = .{};
        for (self.binaries) |b| if (!b.listed) add(&c, b.counts);
        // a summary's failures are in its counts already
        for (self.tests) |t| if (t.binary < self.binaries.len and self.binaries[t.binary].listed) count(&c, t);
        return c;
    }

    /// The counts of binary `b`'s tests.
    pub fn countsOf(self: Results, b: u32) Counts {
        if (!self.binaries[b].listed) return self.binaries[b].counts;
        var c: Counts = .{};
        for (self.tests) |t| if (t.binary == b) count(&c, t);
        return c;
    }
};

/// A copy of `r` with its strings, in `arena`.
pub fn dupe(arena: Allocator, r: Results) Allocator.Error!Results {
    const binaries = try arena.dupe(Binary, r.binaries);
    for (binaries) |*b| {
        b.name = try arena.dupe(u8, b.name);
        b.path = try arena.dupe(u8, b.path);
    }
    const list = try arena.dupe(Test, r.tests);
    for (list) |*t| {
        t.name = try arena.dupe(u8, t.name);
        t.output = try arena.dupe(u8, t.output);
        if (t.place) |*p| p.path = try arena.dupe(u8, p.path);
    }
    return .{ .binaries = binaries, .tests = list };
}

/// Counts `t` in `c`.
fn count(c: *Counts, t: Test) void {
    c.total += 1;
    switch (t.status) {
        .pass => if (t.failed()) {
            c.leaked += 1;
        } else {
            c.pass += 1;
        },
        .fail => c.fail += 1,
        .skip => c.skip += 1,
        .crash => c.crash += 1,
        .timeout => c.timed_out += 1,
        .not_run, .running, .stopped => c.not_run += 1,
    }
}

fn add(to: *Counts, c: Counts) void {
    inline for (@typeInfo(Counts).@"struct".field_names) |f| @field(to, f) += @field(c, f);
}

/// What the counts say, as a line: `3 passed, 1 failed, 1 skipped`, in `arena`.
pub fn line(arena: Allocator, c: Counts) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    const parts = [_]struct { n: u32, word: []const u8 }{
        .{ .n = c.pass, .word = "passed" },
        .{ .n = c.fail, .word = "failed" },
        .{ .n = c.crash, .word = "crashed" },
        .{ .n = c.timed_out, .word = "timed out" },
        .{ .n = c.leaked, .word = "leaked" },
        .{ .n = c.skip, .word = "skipped" },
        .{ .n = c.not_run, .word = "not run" },
    };
    for (parts) |p| {
        if (p.n == 0) continue;
        if (out.items.len != 0) try out.appendSlice(arena, ", ");
        try out.print(arena, "{d} {s}", .{ p.n, p.word });
    }
    if (out.items.len == 0) try out.appendSlice(arena, "no tests");
    return out.items;
}

/// The results the build's summary gives (`tests.parse`), where the
/// protocol could not be spoken: each test run's counts, and its tests
/// that failed, leaked or timed out, in `arena`.
pub fn fromSummary(arena: Allocator, r: tests.Results) Allocator.Error!Results {
    const binaries = try arena.alloc(Binary, r.steps.len);
    for (r.steps, binaries) |s, *b| b.* = .{
        .name = s.name,
        .state = .ran,
        .listed = false,
        .counts = .{ .pass = s.pass, .fail = s.fail, .skip = s.skip, .crash = s.crash, .timed_out = s.timeout, .leaked = s.leaks, .total = s.total },
    };
    // the failures are listed apart from the counts, under no binary
    const list = try arena.alloc(Test, r.failures.len);
    for (r.failures, list) |f, *t| t.* = .{
        .binary = std.math.maxInt(u32),
        .name = f.name,
        .status = if (f.kind == .timed_out) .timeout else .fail,
        .leaks = @intFromBool(f.kind == .leaked),
        .output = f.text,
        .place = f.place,
    };
    return .{ .binaries = binaries, .tests = list };
}

/// The first place in `text` in a file under `root`, or the first place.
pub fn placeIn(arena: Allocator, text: []const u8, root: []const u8) Allocator.Error!?Location {
    var first: ?Location = null;
    var it = std.mem.splitScalar(u8, text, '\n');
    while (it.next()) |l| for (try locations.find(arena, l)) |loc| {
        if (under(root, loc.path)) return loc;
        if (first == null) first = loc;
    };
    return first;
}

/// Whether `path` is in the folder `root`, as Windows compares paths.
fn under(root: []const u8, path: []const u8) bool {
    if (root.len == 0 or path.len <= root.len) return false;
    if (!CompileCommands.samePath(root, path[0..root.len])) return false;
    return path[root.len] == '\\' or path[root.len] == '/';
}
