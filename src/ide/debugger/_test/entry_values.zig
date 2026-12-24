//! Tests: an optimized C program stopped where its functions used their
//! parameters' registers again: their values in Locals and Watch, from the
//! calls its DWARF describes (#622).

const std = @import("std");
const dbg_test = @import("debugger.zig");
const engine_harness = @import("../../../debug/engine/_test/harness.zig");
const Session = @import("Session.zig");

const testing = std.testing;
const valueOf = Session.valueOf;

test "ide debugger entry values: parameters the function no longer has, from its callers' DWARF" {
    var s: Session = undefined;
    try s.init(engine_harness.entry_dwarf_program, "entry_stop");
    defer s.deinit();
    try s.stepUntil(dbg_test.stackFound);
    // `count` was only passed on by `ent_pass`
    const first = try s.rows(0, "query:locals", &.{}, &.{ .{ "count", "14" }, .{ "index", "5" } });
    try testing.expectEqualStrings("14", try valueOf(first, "count"));
    try testing.expectEqualStrings("5", try valueOf(first, "index"));
    const pass = try s.rows(1, "query:locals", &.{}, &.{ .{ "given", "14" }, .{ "index", "5" } });
    try testing.expectEqualStrings("14", try valueOf(pass, "given"));
    try testing.expectEqualStrings("5", try valueOf(pass, "index"));
    const members = try s.rows(0, "query:watches", &.{ "pair->a", "pair->b", "count + 1" }, &.{ .{ "pair->a", "3" }, .{ "pair->b", "4" }, .{ "count + 1", "15" } });
    try testing.expectEqualStrings("3", try valueOf(members, "pair->a"));
    try testing.expectEqualStrings("4", try valueOf(members, "pair->b"));
    try testing.expectEqualStrings("15", try valueOf(members, "count + 1"));
    try s.kill();
}
