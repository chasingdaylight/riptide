//! Which tests a run runs when it is given some (#341): one test, a
//! binary's tests or the failed ones again; every other test keeps its
//! result from the run before.

const std = @import("std");
const results_mod = @import("../test_results.zig");
const TestRun = @import("../TestRun.zig");

const Test = results_mod.Test;
const Binary = results_mod.Binary;

/// Whether binary `name` has a test to run.
pub fn binary(run: *const TestRun, name: []const u8) bool {
    const only = run.options.only orelse return true;
    for (only) |p| if (std.mem.eql(u8, p.binary, name)) return true;
    return false;
}

/// Whether test `name` of binary `bin` is to run.
pub fn testOf(run: *const TestRun, bin: []const u8, name: []const u8) bool {
    const only = run.options.only orelse return true;
    for (only) |p| if (std.mem.eql(u8, p.binary, bin) and (p.name.len == 0 or std.mem.eql(u8, p.name, name))) return true;
    return false;
}

/// Binary `name` as the run before left it, its state at least.
pub fn previousBinary(run: *const TestRun, name: []const u8) Binary {
    for (run.options.previous.binaries) |b| if (std.mem.eql(u8, b.name, name)) return b;
    return .{ .name = name, .state = .ran };
}

/// Test `name` of binary `bin` as the run before left it, as binary `b`'s
/// of this run; not run when it was not there.
pub fn previousTest(run: *const TestRun, b: u32, bin: []const u8, name: []const u8) Test {
    const prev = run.options.previous;
    for (prev.tests) |t| {
        if (t.binary >= prev.binaries.len or !std.mem.eql(u8, prev.binaries[t.binary].name, bin)) continue;
        if (!std.mem.eql(u8, t.name, name)) continue;
        var kept = t;
        kept.binary = b;
        return kept;
    }
    return .{ .binary = b, .name = name };
}

/// The tests of binary `name` in the run before, in order, as binary `b`'s.
pub fn keepAll(run: *TestRun, b: u32, name: []const u8) std.mem.Allocator.Error!void {
    const prev = run.options.previous;
    for (prev.tests) |t| {
        if (t.binary >= prev.binaries.len or !std.mem.eql(u8, prev.binaries[t.binary].name, name)) continue;
        var kept = t;
        kept.binary = b;
        try run.tests.append(run.gpa, kept);
    }
}
