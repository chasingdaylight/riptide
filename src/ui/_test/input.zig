//! Tests: what a window gathers between frames, made a build's input.

const std = @import("std");
const core = @import("../core/__root__.zig");
const Input = @import("../Input.zig");

const testing = std.testing;

test "Input: the mouse follows its events and the buttons their presses" {
    var input: Input = .init(testing.allocator);
    defer input.deinit();
    try testing.expect(!input.pending());
    try input.push(.{ .kind = .mouse_move, .pos = .{ .x = 10, .y = 20 } });
    try input.push(.{ .kind = .press, .key = .left_mouse_button, .pos = .{ .x = 11, .y = 21 } });
    try input.push(.{ .kind = .press, .key = .a });
    try input.push(.{ .kind = .text, .string = "a" });
    try testing.expect(input.pending());
    input.setFocused(true);

    const f = input.frame(.{ .window = @fromBackingInt(7), .client_rect = .{ .max = .{ .x = 640, .y = 480 } }, .now_us = 5000, .dt = 0.25, .modifiers = core.wm.modifier.ctrl });
    try testing.expectEqual(core.PointF32{ .x = 11, .y = 21 }, f.mouse);
    try testing.expectEqual([3]bool{ true, false, false }, f.mouse_buttons_down);
    try testing.expect(f.window_focused);
    try testing.expectEqual(@as(usize, 4), f.events.count);
    try testing.expectEqualStrings("a", f.events.nodes.items[3].v.string);
    try testing.expectEqual(@as(f32, 0.25), f.animation_dt);
    try testing.expectEqual(core.wm.modifier.ctrl, f.modifiers);
    try testing.expectEqual(@as(u64, 5000), f.now_us);

    input.endFrame();
    try testing.expect(!input.pending());
    try input.push(.{ .kind = .release, .key = .left_mouse_button, .pos = .{ .x = 30, .y = 40 } });
    try testing.expectEqual([3]bool{ false, false, false }, input.buttons);
    try input.push(.{ .kind = .press, .key = .right_mouse_button, .pos = .{ .x = 30, .y = 40 } });
    // losing the keyboard lets the buttons go
    input.setFocused(false);
    try testing.expectEqual([3]bool{ false, false, false }, input.buttons);
    try testing.expectEqual(core.PointF32{ .x = 30, .y = 40 }, input.mouse);
}

test "Input: the debugger's animation rates for a frame" {
    const info = Input.animationInfo(1.0 / 60.0);
    try testing.expectApproxEqAbs(@as(f32, 0.5), info.hot_animation_rate, 1e-6);
    try testing.expectEqual(@as(f32, 1), info.focus_animation_rate);
    try testing.expect(info.menu_animation_rate > info.hot_animation_rate);
}
