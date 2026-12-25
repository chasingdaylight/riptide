//! Tests: the debugger's margins show the marks they are given, push the
//! numbers and text over, and say which line and mark a click was on.

const std = @import("std");
const core = @import("../../core/__root__.zig");
const editor = @import("../__root__.zig");
const harness = @import("../../core/_test/harness.zig");
const view_test = @import("view.zig");

const testing = std.testing;
const Mark = editor.debug_margins.Mark;
const Click = editor.debug_margins.Click;

/// The row of `margin` ("p" or "c") for the 0-based `line`, its first.
fn rowBox(fx: *view_test.Fixture, margin: []const u8, line: u64) ?*core.Box {
    var buf: [48]u8 = undefined;
    const suffix = std.mem.print(&buf, "line_margin_{s}_{x}_{d}", .{ margin, line, line }) catch return null;
    return harness.findSuffix(fx.h.state.rootBox() orelse return null, suffix);
}

/// Clicks the middle of `box`; the margin click it made.
fn click(fx: *view_test.Fixture, box: *core.Box) !?Click {
    const at = box.rect.center();
    try fx.h.moveMouse(at.x, at.y);
    try fx.h.press(.left);
    const down = try fx.frame(false);
    try fx.h.release(.left);
    const up = try fx.frame(false);
    return up.margin_click orelse down.margin_click;
}

test "editor debug margins: marks are drawn, and the numbers move over for them" {
    var fx: view_test.Fixture = undefined;
    try fx.init(40);
    defer fx.deinit();
    _ = try fx.frame(false);
    _ = try fx.frame(false);
    const plain = fx.lineBoxes();
    try testing.expect(rowBox(&fx, "c", 2) == null);
    const marks = [_]Mark{ .{ .line = 2, .kind = .breakpoint, .id = 1 }, .{ .line = 4, .kind = .thread, .id = 7 }, .{ .line = 6, .kind = .run_to } };
    fx.debug_marks = &marks;
    _ = try fx.frame(false);
    _ = try fx.frame(false);
    // a breakpoint and a thread draw their own; the line run to, none
    try testing.expectEqual(plain + 2, fx.lineBoxes());
    const p = rowBox(&fx, "p", 2) orelse return error.TestUnexpectedResult;
    const c = rowBox(&fx, "c", 2) orelse return error.TestUnexpectedResult;
    try testing.expect(p.rect.max.x <= c.rect.min.x + 0.5);
    try testing.expect(c.rect.max.x > c.rect.min.x);
}

test "editor debug margins: a click says the line, the margin and the mark" {
    var fx: view_test.Fixture = undefined;
    try fx.init(40);
    defer fx.deinit();
    const marks = [_]Mark{.{ .line = 3, .kind = .breakpoint, .id = 1 }};
    fx.debug_marks = &marks;
    _ = try fx.frame(false);
    _ = try fx.frame(false);
    // an empty row of the catchall margin
    const empty = rowBox(&fx, "c", 5) orelse return error.TestUnexpectedResult;
    const a = (try click(&fx, empty)) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(@as(u64, 5), a.line);
    try testing.expect(!a.priority);
    try testing.expect(a.mark == null);
    // the breakpoint itself
    const bp = rowBox(&fx, "c", 3) orelse return error.TestUnexpectedResult;
    const b = (try click(&fx, bp)) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(@as(u64, 3), b.line);
    try testing.expectEqual(@as(?usize, 0), b.mark);
    // the priority margin
    const pr = rowBox(&fx, "p", 6) orelse return error.TestUnexpectedResult;
    const c = (try click(&fx, pr)) orelse return error.TestUnexpectedResult;
    try testing.expect(c.priority);
    try testing.expectEqual(@as(u64, 6), c.line);
    // a click in the margin does not move the cursor
    try testing.expectEqual(@as(u64, 0), fx.buf.primarySelection().cursor);
}
