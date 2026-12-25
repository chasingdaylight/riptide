//! Breakpoints' conditions in the window: the hits counted, the status bar
//! when a condition has no value, and a log message in the Output view.

const std = @import("std");
const engine_harness = @import("../../../debug/engine/_test/harness.zig");
const Session = @import("Session.zig");
const Fixture = @import("../../_test/frame.zig").Fixture;

const testing = std.testing;

fn hits(s: *Session) !u64 {
    const p = &(s.f.frame.projects.current orelse return error.TestUnexpectedResult);
    return p.settings.debugging.breakpoints.items[0].hit_count;
}

test "ide conditions: a conditional breakpoint counts the hit it stops at" {
    var s: Session = undefined;
    try s.initWith(engine_harness.conditions_program, "loop_call", "i == 7");
    defer s.deinit();
    try testing.expectEqual(@as(u64, 1), try hits(&s));
    const want = try s.arena.allocator().print("Stopped at a breakpoint at conditions.c:{d}", .{s.line});
    try testing.expectEqualStrings(want, s.f.frame.status);
    const rows = try s.rows(0, "query:locals", &.{}, &.{.{ "i", "7" }});
    try testing.expectEqualStrings("7", try Session.valueOf(rows, "i"));
    try s.kill();
}

test "ide conditions: the status bar says why a condition has no value" {
    var s: Session = undefined;
    try s.initWith(engine_harness.conditions_program, "loop_call", "missing == 7");
    defer s.deinit();
    try testing.expectEqual(@as(u64, 1), try hits(&s));
    const want = try s.arena.allocator().print("Stopped at a breakpoint whose condition could not be evaluated (`missing` could not be found) at conditions.c:{d}", .{s.line});
    try testing.expectEqualStrings(want, s.f.frame.status);
    try s.kill();
}

test "ide conditions: a breakpoint with a log message writes to the Output view" {
    var s: Session = undefined;
    try s.initWith(engine_harness.conditions_program, "loop_call", "i > 7");
    defer s.deinit();
    const io = testing.io;
    const p = &(s.f.frame.projects.current orelse return error.TestUnexpectedResult);
    try p.setEntryField(io, .breakpoint, 0, "log_message", "round {i}");
    try testing.expectEqual(1, try hits(&s));
    try s.f.frame.queue.push("run", .{});
    try s.stepUntil(ended);
    try testing.expectEqual(2, try hits(&s));
    try testing.expect(std.mem.find(u8, s.f.frame.debugger.output.items, "round 9\n") != null);
    // in the project's file, and no number refused
    try p.setEntryField(io, .breakpoint, 0, "ignore_hits", " 12 ");
    try p.setEntryField(io, .breakpoint, 0, "ignore_hits", "few");
    try testing.expectEqual(12, p.settings.debugging.breakpoints.items[0].ignore_hits);
    try p.reloadSettings(io);
    const b = p.settings.debugging.breakpoints.items[0];
    try testing.expectEqual(12, b.ignore_hits);
    try testing.expectEqualStrings("round {i}", b.log_message);
}

fn ended(f: *Fixture) bool {
    return !f.frame.debugger.active();
}

test "ide export names: the frame Windows starts a thread in" {
    var s: Session = undefined;
    try s.initWith(engine_harness.conditions_program, "loop_call", "");
    defer s.deinit();
    // the frames are read on a worker
    try s.stepUntil(framesRead);
    const rows = s.f.frame.debugger.stack.rows;
    const at = rows[rows.len - 1].place;
    try testing.expect(std.ascii.startsWithIgnoreCase(at.module, "ntdll"));
    try testing.expect(std.mem.startsWith(u8, at.procedure, "RtlUserThreadStart+0x"));
    try s.kill();
}

fn framesRead(f: *Fixture) bool {
    return f.frame.debugger.stack.rows.len > 1;
}
