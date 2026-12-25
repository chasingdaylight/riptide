//! Tests: Alt and a click adds a cursor, and Alt and a drag selects a
//! column, a selection a line.

const std = @import("std");
const text = @import("rstd").text;
const core = @import("../../core/__root__.zig");
const view_test = @import("view.zig");

const testing = std.testing;
const left: core.MouseButton = .left;

fn altPress(fx: *view_test.Fixture) !void {
    fx.h.buttons[left.index()] = true;
    try fx.h.push(.{ .kind = .press, .key = left.key(), .modifiers = core.wm.modifier.alt });
}

/// A fixture whose lines are the alphabet, settled.
fn alphabet(fx: *view_test.Fixture) !void {
    try fx.init(0);
    var t: std.ArrayList(u8) = .empty;
    defer t.deinit(testing.allocator);
    for (0..20) |_| try t.appendSlice(testing.allocator, "abcdefghijklmnopqrstuvwxyz\n");
    try fx.buf.replace(.{ .min = 0, .max = 0 }, t.items);
    try fx.buf.setSelections(&.{.at(0)}, 0);
    _ = try fx.frame(true);
    _ = try fx.frame(true);
}

test "editor: Alt and a click adds a cursor" {
    var fx: view_test.Fixture = undefined;
    try alphabet(&fx);
    defer fx.deinit();
    try fx.h.moveMouse(120, 60);
    try altPress(&fx);
    _ = try fx.frame(true);
    try fx.h.release(left);
    _ = try fx.frame(true);
    try testing.expectEqual(@as(usize, 2), fx.buf.selections.items.len);
}

test "editor: Alt and a drag selects a column" {
    var fx: view_test.Fixture = undefined;
    try alphabet(&fx);
    defer fx.deinit();
    try fx.h.moveMouse(100, 10);
    try altPress(&fx);
    _ = try fx.frame(true);
    try fx.h.moveMouse(160, 100);
    _ = try fx.frame(true);
    try fx.h.release(left);
    _ = try fx.frame(true);
    const selections = fx.buf.selections.items;
    try testing.expect(selections.len >= 3);
    const first = text.columns.of(&fx.buf, selections[0].mark, 4);
    const second = text.columns.of(&fx.buf, selections[0].cursor, 4);
    try testing.expect(first < second);
    for (selections, 0..) |s, i| {
        try testing.expectEqual(@as(u64, i), fx.buf.lineOf(s.cursor));
        try testing.expectEqual(first, text.columns.of(&fx.buf, s.mark, 4));
        try testing.expectEqual(second, text.columns.of(&fx.buf, s.cursor, 4));
    }
    // the primary one where the mouse is
    try testing.expectEqual(selections.len - 1, fx.buf.primary);
}
