//! Tests: a tab's settings, opened by its gear button: its font size, which
//! every view's tab has, and a text tab's line numbers, kept in the layout.

const std = @import("std");
const frame_test = @import("frame.zig");
const panels = @import("../../ui/panels/__root__.zig");
const text_settings = @import("../text_settings.zig");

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
    try testing.expectEqual(@as(?f32, 16), panels.View.fontSize(tab));
    try testing.expect(settings.open);

    try f.click(.left, "###show_line_numbers");
    try testing.expect(!text_settings.lineNumbers(tab));
    try f.key(.esc, 0);
    try testing.expect(!settings.open);

    // both are kept in the layout, and read back
    const text = try panels.config.write(testing.allocator, f.frame.tree);
    defer testing.allocator.free(text);
    var back = try panels.config.read(testing.allocator, text);
    defer back.deinit();
    var found = false;
    var it: ?*panels.Panel = back.root;
    while (it) |q| : (it = q.nextPre(back.root)) for (q.tabs.items) |t| if (std.mem.eql(u8, t.expr, tab.expr)) {
        found = true;
        try testing.expectEqual(@as(?f32, 16), panels.View.fontSize(t));
        try testing.expect(!text_settings.lineNumbers(t));
    };
    try testing.expect(found);
}

test "ide tab settings: every view's tab has a font size, which its view is built at" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 1200, .y = 900 };
    for (0..3) |_| try f.step();
    const tab = files: {
        var it: ?*panels.Panel = f.frame.tree.root;
        while (it) |q| : (it = q.nextPre(f.frame.tree.root)) for (q.tabs.items) |t| if (std.mem.eql(u8, t.view, "files")) break :files t;
        return error.TestUnexpectedResult;
    };
    try f.frame.queue.push("tab_settings", .{ .tab = tab.id });
    try f.step();
    try testing.expect(f.frame.panel_frame.tab_settings.open);
    try f.key(.esc, 0);

    try f.frame.queue.push("inc_view_font_size", .{ .tab = tab.id });
    try f.step();
    try testing.expectEqual(@as(?f32, f.frame.font_size + 1), panels.View.fontSize(tab));
}
