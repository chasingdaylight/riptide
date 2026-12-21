//! Tests: colors from hue, saturation and value; the color tooltip; and the
//! pickers dragged, clamped and canceled.

const std = @import("std");
const core = @import("../../core/__root__.zig");
const harness = @import("../../core/_test/harness.zig");
const w = @import("../__root__.zig");

const testing = std.testing;
const Harness = harness.Harness;

fn expectRgba(expected: [4]f32, c: core.RGBAf32) !void {
    for (expected, [4]f32{ c.r, c.g, c.b, c.a }) |e, a| try testing.expectApproxEqAbs(e, a, 0.0001);
}

fn expectLabel(ui: *core.State, string: []const u8) !void {
    const tip = ui.tooltip_root orelse return error.TestUnexpectedResult;
    _ = harness.findString(tip, string) orelse {
        std.debug.print("no label {s}\n", .{string});
        return error.TestUnexpectedResult;
    };
}

test "widgets: colors from hue, saturation and value" {
    try expectRgba(.{ 1, 0, 0, 1 }, w.rgbaFromHsva(0, 1, 1, 1));
    try expectRgba(.{ 0, 1, 0, 0.5 }, w.rgbaFromHsva(1.0 / 3.0, 1, 1, 0.5));
    try expectRgba(.{ 0, 0, 1, 1 }, w.rgbaFromHsva(2.0 / 3.0, 1, 1, 1));
    try expectRgba(.{ 1, 0, 0, 1 }, w.rgbaFromHsva(1, 1, 1, 1));
    try expectRgba(.{ 0.5, 0.5, 0.5, 1 }, w.rgbaFromHsva(0.7, 0, 0.5, 1));
}

test "widgets: the color tooltip, with alpha" {
    var h: Harness = .init(null);
    defer h.deinit();
    try h.moveMouse(50, 50);
    const ui = try h.begin();
    try w.colorTooltip(ui, 0, 1, 1, 0.5);
    try expectLabel(ui, "Hex: #ff00007f");
    try expectLabel(ui, "Red: 1.00");
    try expectLabel(ui, "Alpha: 0.50");
    try h.end();
}

/// The saturation and value picker, 100 square at 0, 0, for hue 0.
fn satValFrame(h: *Harness, sv: *[2]f32) !void {
    const ui = try h.begin();
    _ = try ui.setNext(.pref_width, .px(100, 1));
    _ = try ui.setNext(.pref_height, .px(100, 1));
    _ = try w.satValPicker(ui, 0, &sv[0], &sv[1], "sv");
    try h.end();
}

test "widgets: the saturation and value picker drags, clamps and cancels" {
    var h: Harness = .init(null);
    defer h.deinit();
    var sv: [2]f32 = .{ 0.9, 0.9 };
    try satValFrame(&h, &sv);
    try testing.expectEqual([2]f32{ 0.9, 0.9 }, sv);

    try h.moveMouse(25, 75);
    try h.press(.left);
    {
        const ui = try h.begin();
        _ = try ui.setNext(.pref_width, .px(100, 1));
        _ = try ui.setNext(.pref_height, .px(100, 1));
        _ = try w.satValPicker(ui, 0, &sv[0], &sv[1], "sv");
        try expectLabel(ui, "Hex: #3f2f2f");
        try expectLabel(ui, "Sat: 0.25");
        try h.end();
    }
    try testing.expectEqual([2]f32{ 0.25, 0.25 }, sv);

    // past the corner: clamped
    try h.moveMouse(150, -20);
    try satValFrame(&h, &sv);
    try testing.expectEqual([2]f32{ 1, 1 }, sv);

    // cancel: back to what the press picked, and the drag is over
    try h.push(.{ .kind = .press, .slot = .cancel, .key = .esc });
    try satValFrame(&h, &sv);
    try testing.expectEqual([2]f32{ 0.25, 0.25 }, sv);
    try h.moveMouse(50, 50);
    try satValFrame(&h, &sv);
    try testing.expectEqual([2]f32{ 0.25, 0.25 }, sv);
    try h.release(.left);
    try satValFrame(&h, &sv);
}

/// The hue and alpha pickers, bars 20 by 100 side by side at 0, 0.
fn barsFrame(h: *Harness, hue: *f32, alpha: *f32) !void {
    const ui = try h.begin();
    _ = try ui.setNext(.pref_width, .px(40, 1));
    _ = try ui.setNext(.pref_height, .px(100, 1));
    _ = try ui.rowBegin();
    _ = try ui.push(.pref_width, .px(20, 1));
    _ = try ui.push(.pref_height, .px(100, 1));
    _ = try w.huePicker(ui, hue, 1, 1, "hue");
    _ = try w.alphaPicker(ui, alpha, "alpha");
    _ = ui.pop(.pref_height);
    _ = ui.pop(.pref_width);
    _ = ui.rowEnd();
    try h.end();
}

test "widgets: the hue and alpha pickers" {
    var h: Harness = .init(null);
    defer h.deinit();
    var hue: f32 = 0;
    var alpha: f32 = 1;
    try barsFrame(&h, &hue, &alpha);

    try h.moveMouse(10, 50);
    try h.press(.left);
    try barsFrame(&h, &hue, &alpha);
    try testing.expectEqual(@as(f32, 0.5), hue);
    try testing.expectEqual(@as(f32, 1), alpha);
    try h.moveMouse(10, 150);
    try barsFrame(&h, &hue, &alpha);
    try testing.expectEqual(@as(f32, 1), hue);
    try h.release(.left);
    try barsFrame(&h, &hue, &alpha);

    try h.moveMouse(30, 25);
    try h.press(.left);
    try barsFrame(&h, &hue, &alpha);
    try testing.expectEqual(@as(f32, 0.75), alpha);
    try testing.expectEqual(@as(f32, 1), hue);
    try h.moveMouse(30, 90);
    try barsFrame(&h, &hue, &alpha);
    try testing.expectApproxEqAbs(@as(f32, 0.1), alpha, 0.0001);
    try h.push(.{ .kind = .press, .slot = .cancel, .key = .esc });
    try barsFrame(&h, &hue, &alpha);
    try testing.expectEqual(@as(f32, 0.75), alpha);
    try h.release(.left);
    try barsFrame(&h, &hue, &alpha);
}
