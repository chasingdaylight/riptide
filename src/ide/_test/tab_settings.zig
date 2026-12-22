//! Tests: a text tab's settings, opened by its gear button: its font size
//! and its line numbers.

const std = @import("std");
const core = @import("../../ui/core/__root__.zig");
const frame_test = @import("frame.zig");
const text_view = @import("../text_view.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

test "ide tab settings: a text tab's gear opens its font size and line numbers" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 1200, .y = 900 };
    try f.openSamples();
    for (0..3) |_| try f.step();
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    var buf: [64]u8 = undefined;
    try f.click(.left, try std.mem.print(&buf, "\u{2026}###edit_view_{d}", .{tab.id}));
    const settings = &f.frame.panel_frame.tab_settings;
    try testing.expect(settings.open);
    try testing.expectEqual(tab.id, settings.tab);
    for (0..2) |_| try f.step();

    // a double click edits the font size, and Return sets it
    const p = try f.center("###tab_font_size");
    try f.h.moveMouse(p.x, p.y);
    try f.step();
    for (0..2) |_| {
        try f.h.press(.left);
        try f.h.release(.left);
    }
    for (0..2) |_| try f.step();
    try f.typeText("16");
    try f.key(.@"return", 0);
    const st = try f.frame.panel_frame.states.get(text_view.TabState, tab.id);
    try testing.expectEqual(@as(f32, 16), st.font_size);
    try testing.expect(settings.open);

    try f.click(.left, "###show_line_numbers");
    try testing.expect(!st.settings.line_numbers);
    try f.key(.esc, 0);
    try testing.expect(!settings.open);
}
