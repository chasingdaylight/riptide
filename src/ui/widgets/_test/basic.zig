//! Tests: labels, buttons, dividers, expanders, sort headers and panes,
//! built over frames with synthetic events.

const std = @import("std");
const core = @import("../../core/__root__.zig");
const font = @import("rstd").rgl.font.cache;
const fonts = @import("../../core/_test/fonts.zig");
const harness = @import("../../core/_test/harness.zig");
const w = @import("../__root__.zig");

const testing = std.testing;
const flag = core.box_flag;
const Harness = harness.Harness;
const Signal = core.Signal;
const State = core.State;

/// A label, a button and a hover label down a column 100 wide, each 30
/// tall: the button at y 30 to 60, the hover label at 60 to 90.
fn column(ui: *State) ![3]Signal {
    _ = try ui.setNext(.pref_width, .px(100, 1));
    _ = try ui.setNext(.pref_height, .childrenSum(1));
    _ = try ui.columnBegin();
    _ = try ui.push(.pref_width, .pct(1, 0));
    defer _ = ui.pop(.pref_width);
    _ = try ui.push(.pref_height, .px(30, 1));
    defer _ = ui.pop(.pref_height);
    const out: [3]Signal = .{ try w.label(ui, "a label##not a key"), try w.button(ui, "OK"), try w.hoverLabel(ui, "link") };
    _ = ui.columnEnd();
    return out;
}

fn columnFrame(h: *Harness) ![3]Signal {
    const ui = try h.begin();
    const s = try column(ui);
    try h.end();
    return s;
}

test "widgets: a label has no key; a button clicks" {
    var h: Harness = .init(null);
    defer h.deinit();
    var s = try columnFrame(&h);
    try testing.expect(s[0].box.key.isZero());
    try testing.expectEqualStrings("a label", s[0].box.displayString());
    try testing.expectEqualStrings("OK", s[1].box.displayString());
    try testing.expect(s[1].box.has(flag.clickable | flag.draw_border));

    try h.moveMouse(50, 45);
    s = try columnFrame(&h);
    try testing.expect(s[1].hovering() and !s[0].hovering());
    try h.press(.left);
    try h.release(.left);
    s = try columnFrame(&h);
    try testing.expect(s[1].clicked());
    try harness.expectRect(.{ 0, 30, 100, 60 }, s[1].box);
}

test "widgets: a hover label has a border only while hovered" {
    var h: Harness = .init(null);
    defer h.deinit();
    var s = try columnFrame(&h);
    try testing.expect(!s[2].box.has(flag.draw_border));
    try h.moveMouse(50, 75);
    s = try columnFrame(&h);
    try testing.expect(s[2].hovering() and s[2].box.has(flag.draw_border));
    try h.press(.left);
    try h.release(.left);
    s = try columnFrame(&h);
    try testing.expect(s[2].clicked());
}

test "widgets: a divider is a line across its parent with an em at each end" {
    var h: Harness = .init(null);
    defer h.deinit();
    var line: *core.Box = undefined;
    for (0..2) |_| {
        const ui = try h.begin();
        _ = try ui.setNext(.pref_width, .px(200, 1));
        _ = try ui.setNext(.pref_height, .childrenSum(1));
        _ = try ui.columnBegin();
        _ = try ui.push(.pref_width, .pct(1, 0));
        try w.divider(ui, .px(20, 1));
        _ = ui.pop(.pref_width);
        const col = ui.columnEnd().box;
        try h.end();
        // the divider's box, its middle child, and that one's middle child
        const div = col.first orelse return error.TestUnexpectedResult;
        const mid = (div.first orelse return error.TestUnexpectedResult).next orelse return error.TestUnexpectedResult;
        line = (mid.first orelse return error.TestUnexpectedResult).next orelse return error.TestUnexpectedResult;
    }
    // 24 pixels to an em by default; the spacers of half the height give
    // up some of theirs to the line's tenth of an em
    try harness.expectRect(.{ 24, 8, 176, 10 }, line);
    try testing.expect(line.has(flag.draw_background));
}

test "widgets: an expander's icon follows its state; a sort header's arrow its order" {
    var h: Harness = .init(null);
    defer h.deinit();
    var ex: Signal = undefined;
    var sorted: Signal = undefined;
    var unsorted: Signal = undefined;
    for (0..3) |i| {
        if (i == 1) try h.moveMouse(10, 10);
        if (i == 2) {
            try h.press(.left);
            try h.release(.left);
        }
        const ui = try h.begin();
        _ = try ui.push(.pref_width, .px(100, 1));
        _ = try ui.setNext(.child_layout_axis, .y);
        _ = try ui.setNext(.pref_height, .childrenSum(1));
        _ = try ui.columnBegin();
        ex = try w.expander(ui, i != 2, "tree row");
        sorted = try w.sortHeader(ui, true, true, "Name");
        unsorted = try w.sortHeader(ui, false, true, "Size");
        _ = ui.columnEnd();
        _ = ui.pop(.pref_width);
        try h.end();
    }
    try testing.expect(ex.clicked());
    try testing.expectEqualStrings(">", ex.box.displayString());
    try testing.expectEqual(core.wm.Cursor.hand_point, ex.box.hover_cursor);
    try testing.expectEqual(@as(u64, 2), sorted.box.child_count);
    const arrow = sorted.box.first orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("^", arrow.displayString());
    try testing.expectEqual(@as(u64, 1), unsorted.box.child_count);
}

test "widgets: a pane is where it is put, its children as wide as it" {
    var h: Harness = .init(null);
    defer h.deinit();
    var pane: Signal = undefined;
    var child: Signal = undefined;
    for (0..3) |i| {
        if (i == 2) {
            try h.moveMouse(70, 50);
            try h.press(.left);
        }
        const ui = try h.begin();
        _ = try w.paneBegin(ui, .{ .min = .{ .x = 50, .y = 40 }, .max = .{ .x = 150, .y = 140 } }, "pane");
        child = try w.label(ui, "inside");
        pane = w.paneEnd(ui);
        try h.end();
    }
    try harness.expectRect(.{ 50, 40, 150, 140 }, pane.box);
    try harness.expectRect(.{ 50, 40, 150, 70 }, child.box);
    try testing.expect(pane.pressed());
}

test "widgets: a long string is broken into labels that fit" {
    var cache: font.Cache = .init(testing.allocator);
    defer cache.deinit();
    const sans = try fonts.open(&cache, fonts.main);
    var h: Harness = .init(&cache);
    defer h.deinit();
    const ui = try h.begin();
    _ = try ui.push(.font, sans);
    _ = try ui.push(.font_size, 14);
    // as the window draws text
    _ = try ui.push(.text_raster_flags, .{ .smooth = true, .hinted = true });
    const parent = ui.top(.parent) orelse return error.TestUnexpectedResult;
    const before = parent.child_count;
    try w.labelMultiline(ui, 80, "one two three four five six");
    // the empty column box, then a label per line
    const lines = parent.child_count - before - 1;
    try testing.expect(lines >= 2 and lines <= 5);
    var b = parent.last;
    while (b) |box| : (b = box.prev) {
        if (box.child_count != 0 or box.display_fruns.dim.x == 0) break;
        try testing.expect(box.display_fruns.dim.x <= 80);
    }
    _ = ui.pop(.text_raster_flags);
    _ = ui.pop(.font_size);
    _ = ui.pop(.font);
    try h.end();
}
