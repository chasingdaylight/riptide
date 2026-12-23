//! Tests: animated values, and the hot and scroll animation of boxes.

const std = @import("std");
const core = @import("../__root__.zig");
const harness = @import("harness.zig");

const testing = std.testing;
const flag = core.box_flag;
const Harness = harness.Harness;
const Key = core.Key;

fn animFrame(h: *Harness, key: Key, target: f32, opts: core.AnimOptions) !f32 {
    const ui = try h.begin();
    const v = try ui.animate(key, target, opts);
    try h.end();
    return v;
}

test "core: an animated value moves toward its target and settles there" {
    var h: Harness = .init(null);
    defer h.deinit();
    const key: Key = .fromString(.zero, "value");
    const half: core.AnimOptions = .{ .rate = 0.5 };

    try testing.expectEqual(@as(f32, 0), try animFrame(&h, key, 1, half));
    try testing.expect(h.state.animating());
    try testing.expectEqual(@as(f32, 0.5), try animFrame(&h, key, 1, half));
    try testing.expectEqual(@as(f32, 0.75), try animFrame(&h, key, 1, half));
    try testing.expectEqual(@as(f32, 0.875), try animFrame(&h, key, 1, half));

    // within the epsilon (0.005) it is the target, and nothing moves
    var v: f32 = 0;
    var frames: usize = 0;
    while (v != 1) : (frames += 1) {
        try testing.expect(frames < 10);
        v = try animFrame(&h, key, 1, half);
    }
    try testing.expectEqual(@as(usize, 5), frames);
    try testing.expect(!h.state.animating());

    // a new target, from where it is
    try testing.expectEqual(@as(f32, 1), try animFrame(&h, key, 0, half));
    try testing.expectEqual(@as(f32, 0.5), try animFrame(&h, key, 0, half));

    // reset starts over from the initial value
    try testing.expectEqual(@as(f32, 0.25), try animFrame(&h, key, 1, .{ .rate = 0.5, .initial = 0.25, .reset = true }));
    try testing.expectEqual(@as(f32, 0.625), try animFrame(&h, key, 1, half));

    // a rate of 1 jumps
    try testing.expectEqual(@as(f32, 0), try animFrame(&h, key, 0, .{ .rate = 1 }));
}

test "core: an animated value not asked for in two builds is dropped" {
    var h: Harness = .init(null);
    defer h.deinit();
    const key: Key = .fromString(.zero, "value");
    const half: core.AnimOptions = .{ .rate = 0.5 };
    _ = try animFrame(&h, key, 1, half);

    // one build without it: kept
    _ = try h.begin();
    try h.end();
    try testing.expectEqual(@as(f32, 0.75), try animFrame(&h, key, 1, half));

    // two: dropped, and made again at its initial value
    for (0..2) |_| {
        _ = try h.begin();
        try h.end();
    }
    try testing.expectEqual(@as(f32, 0), try animFrame(&h, key, 1, half));
}

test "core: a hovered box's hot animation rises and falls" {
    var h: Harness = .init(null);
    defer h.deinit();
    var box: *core.Box = undefined;
    for (0..4) |i| {
        if (i == 1) try h.moveMouse(50, 15);
        if (i == 3) try h.moveMouse(300, 200);
        const ui = try h.begin();
        _ = try ui.setNext(.pref_width, .px(100, 1));
        _ = try ui.setNext(.pref_height, .px(30, 1));
        box = try ui.buildBoxFromString(flag.clickable, "button");
        _ = ui.signalFromBox(box);
        try h.end();
        const expected = [_]f32{ 0, 0.5, 0.75, 0.375 };
        try testing.expectEqual(expected[i], box.hot_t);
    }
}

test "core: a hot animation that falls settles at 0 and stays there" {
    var h: Harness = .init(null);
    defer h.deinit();
    var box: *core.Box = undefined;
    try h.moveMouse(50, 15);
    for (0..40) |i| {
        if (i == 20) try h.moveMouse(300, 200);
        const ui = try h.begin();
        _ = try ui.setNext(.pref_width, .px(100, 1));
        _ = try ui.setNext(.pref_height, .px(30, 1));
        box = try ui.buildBoxFromString(flag.clickable, "button");
        _ = ui.signalFromBox(box);
        try h.end();
        if (i == 19) try testing.expectEqual(@as(f32, 1), box.hot_t);
    }
    try testing.expectEqual(@as(f32, 0), box.hot_t);
    try testing.expect(!h.state.animating());
}

test "core: scrolling moves the view's target, and the view after it" {
    var h: Harness = .init(null);
    defer h.deinit();
    var pane: *core.Box = undefined;
    const Step = struct { scroll: f32 = 0, target: f32, off: f32 };
    const steps = [_]Step{
        .{ .target = 0, .off = 0 },
        .{ .scroll = 80, .target = 80, .off = 40 },
        .{ .target = 80, .off = 60 },
        .{ .target = 80, .off = 70 },
        // too far: the target stops where the contents end (300 - 100)
        .{ .scroll = 400, .target = 200, .off = 135 },
    };
    try h.moveMouse(50, 50);
    for (steps) |step| {
        if (step.scroll != 0) try h.push(.{ .kind = .scroll, .delta_2f32 = .{ .x = 0, .y = step.scroll } });
        const ui = try h.begin();
        _ = try ui.setNext(.pref_width, .px(100, 1));
        _ = try ui.setNext(.pref_height, .px(100, 1));
        _ = try ui.setNext(.child_layout_axis, .y);
        pane = try ui.buildBoxFromString(flag.view_scroll_y | flag.view_clamp_y, "pane");
        _ = try ui.push(.parent, pane);
        _ = try ui.setNext(.pref_height, .px(300, 1));
        _ = try ui.buildBoxFromString(0, "contents");
        _ = ui.pop(.parent);
        _ = ui.signalFromBox(pane);
        try h.end();
        try testing.expectEqual(step.target, pane.view_off_target.y);
        try testing.expectEqual(step.off, pane.view_off.y);
    }
}
