//! Tests: a tab that waits to be looked at pulses, and stops once it has
//! the focus or is closed.

const std = @import("std");
const frame_test = @import("frame.zig");
const Attention = @import("../Attention.zig");
const Panel = @import("../Panel.zig");

const testing = std.testing;

test "attention: the strength goes up to 1 and back in a period" {
    const a: Attention = .{ .tab = 1, .since_us = 500 };
    try testing.expectApproxEqAbs(@as(f32, 0), a.strength(500), 0.001);
    try testing.expectApproxEqAbs(@as(f32, 1), a.strength(500 + Attention.period_us / 2), 0.001);
    try testing.expectApproxEqAbs(@as(f32, 0), a.strength(500 + Attention.period_us), 0.001);
}

test "attention: a tab pulses until it is pressed, and one closed no longer" {
    var f: frame_test.Fixture = undefined;
    try f.init();
    defer f.deinit();
    const b = f.left.tabs.items[1];
    f.frame.attention.call(b.id);
    for (0..6) |_| try f.step();
    try testing.expect(f.frame.attention.drawn);
    const box = try f.box("###attention", .{});
    const tab = try f.box("tab_{d}", .{b.id});
    try testing.expectEqual(tab, box.parent orelse return error.TestUnexpectedResult);
    try testing.expectEqual(tab.rect, box.rect);
    try f.click(.left, try f.tabTitle(b.id));
    try testing.expectEqual(b, f.left.selected_tab);
    try testing.expectEqual(@as(Panel.Id, 0), f.frame.attention.tab);
    try testing.expect(!f.frame.attention.drawn);

    // the selected tab of a panel without the focus
    const c = f.right.tabs.items[0];
    f.frame.attention.call(c.id);
    try f.step();
    try testing.expect(f.frame.attention.drawn);
    try f.frame.push(.close_tab, .{ .tab = c.id });
    try f.step();
    try f.step();
    try testing.expectEqual(@as(Panel.Id, 0), f.frame.attention.tab);
}
