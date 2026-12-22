//! Tests: the notes' column shows a line's note before its number, and
//! moves the numbers over for it.

const std = @import("std");
const editor = @import("../__root__.zig");
const harness = @import("../../core/_test/harness.zig");
const view_test = @import("view.zig");

const testing = std.testing;

test "editor annotations: a line's note before its number" {
    var fx: view_test.Fixture = undefined;
    try fx.init(40);
    defer fx.deinit();
    _ = try fx.frame(false);
    _ = try fx.frame(false);
    const root = fx.h.state.rootBox() orelse return error.TestUnexpectedResult;
    const plain = harness.findSuffix(root, "line_num") orelse return error.TestUnexpectedResult;
    const plain_x = plain.rect.min.x;

    const notes = [_]editor.Annotation{ .{}, .{ .text = "abc1234 Ann", .tag = "weak" }, .{}, .{ .text = "def5678 Bo" } };
    fx.annotations = &notes;
    _ = try fx.frame(false);
    _ = try fx.frame(false);
    const root2 = fx.h.state.rootBox() orelse return error.TestUnexpectedResult;
    const one = harness.findSuffix(root2, "note_1") orelse return error.TestUnexpectedResult;
    try testing.expect(harness.findSuffix(root2, "note_3") != null);
    // lines without a note, and past the notes, have none
    try testing.expect(harness.findSuffix(root2, "note_2") == null);
    try testing.expect(harness.findSuffix(root2, "note_5") == null);
    const num = harness.findSuffix(root2, "line_num") orelse return error.TestUnexpectedResult;
    try testing.expect(num.rect.min.x >= one.rect.max.x - 0.5);
    try testing.expect(num.rect.min.x > plain_x);
}
