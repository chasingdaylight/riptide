//! Tests: Alt and a drag in a text tab selects a column, and leaves the
//! menu bar and the tab's settings alone.

const std = @import("std");
const core = @import("../../ui/core/__root__.zig");
const frame_test = @import("frame.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const m = core.wm.modifier;

test "ide cursors: Alt and a drag selects a column in a text tab" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 800, .y = 600 };
    try f.openSamples();
    _ = try f.frame.documents.adopt("lines.zig", try testing.allocator.dupe(u8, "abcdefgh\nabcdefgh\nabcdefgh\n"));
    try f.frame.openFile("lines.zig");
    for (0..3) |_| try f.step();
    const doc = f.frame.documents.find("lines.zig") orelse return error.TestUnexpectedResult;
    const at = try f.center("text_container");
    // the text is wider than its panel
    const x = 200;
    const tabs = f.frame.tree.focused.tabs.items.len;
    try f.h.push(.{ .kind = .press, .key = .alt });
    try f.step();
    try f.h.moveMouse(x, at.y);
    f.h.buttons[core.MouseButton.left.index()] = true;
    try f.h.push(.{ .kind = .press, .key = core.MouseButton.left.key(), .modifiers = m.alt });
    try f.step();
    try f.h.moveMouse(x + 30, at.y + 40);
    try f.step();
    try f.h.release(.left);
    try f.step();
    try f.h.push(.{ .kind = .release, .key = .alt });
    try f.step();
    try f.step();
    try testing.expect(!f.frame.panel_frame.tab_settings.open);
    try testing.expectEqual(tabs, f.frame.tree.focused.tabs.items.len);
    try testing.expect(!f.frame.panel_frame.menu_bar.focused);
    try testing.expect(doc.buf.selections.items.len >= 2);
}
