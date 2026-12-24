//! Tests: Zig's slices, optionals, error unions and tagged unions in the
//! Locals view of the Zig test program stopped at a breakpoint (#257).
const std = @import("std");
const engine_harness = @import("../../../debug/engine/_test/harness.zig");
const Session = @import("Session.zig");

const testing = std.testing;
const valueOf = Session.valueOf;

test "ide debugger zig types: a slice, a string, optionals, error unions and tagged unions as Zig means them" {
    var s: Session = undefined;
    try s.init(engine_harness.zig_program, "views_end");
    defer s.deinit();
    // each as its type view or hook shows it
    const rows = try s.rows(0, "query:locals", &.{}, &.{ .{ "maybe", "13" }, .{ "shape", "13" } });
    try testing.expectEqualStrings("[13, 14, 15]", try valueOf(rows, "slice"));
    try testing.expect(std.mem.startsWith(u8, try valueOf(rows, "name"), "\"zed\""));
    try testing.expectEqualStrings("13", try valueOf(rows, "maybe"));
    try testing.expectEqualStrings("\"null\"", try valueOf(rows, "none"));
    try testing.expectEqualStrings("13", try valueOf(rows, "good"));
    try testing.expect(std.mem.endsWith(u8, try valueOf(rows, "bad"), "error.Worse (145)"));
    try testing.expectEqualStrings("13", try valueOf(rows, "shape"));
    try testing.expectEqualStrings("\".none\"", try valueOf(rows, "blank"));
    // a slice indexed as its elements; `raw` the members as they are
    const ws = try s.rows(0, "query:watches", &.{ "slice[1]", "raw(maybe)", "raw(shape).tag" }, &.{.{ "slice[1]", "14" }});
    try testing.expectEqualStrings("14", try valueOf(ws, "slice[1]"));
    try testing.expectEqualStrings("{13, 1}", try valueOf(ws, "raw(maybe)"));
    try testing.expect(std.mem.endsWith(u8, try valueOf(ws, "raw(shape).tag"), ".square (1)"));

    try s.kill();
}
