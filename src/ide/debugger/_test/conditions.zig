//! Breakpoints' conditions in the window: hits counted where the program
//! stops, and the status bar when a condition has no value.

const std = @import("std");
const engine_harness = @import("../../../debug/engine/_test/harness.zig");
const Session = @import("Session.zig");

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
