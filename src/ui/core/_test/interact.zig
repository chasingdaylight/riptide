//! Tests: interaction over frames (hover, press, click, double and triple
//! click, drag, release), keyboard focus navigation, and copy and paste
//! through the frame's clipboard data.

const std = @import("std");
const core = @import("../__root__.zig");
const harness = @import("harness.zig");

const testing = std.testing;
const flag = core.box_flag;
const ef = core.event_flag;
const Harness = harness.Harness;
const Signal = core.Signal;
const State = core.State;

/// Two buttons side by side: "one" at x 0 to 100, "two" at 100 to 200,
/// both 30 tall; their signals.
fn buttons(ui: *State) ![2]Signal {
    var out: [2]Signal = undefined;
    for ([_][]const u8{ "one", "two" }, &out) |name, *sig| {
        _ = try ui.setNext(.pref_width, .px(100, 1));
        _ = try ui.setNext(.pref_height, .px(30, 1));
        sig.* = ui.signalFromBox(try ui.buildBoxFromString(flag.clickable, name));
    }
    return out;
}

/// One frame of the two buttons, with the events queued before it.
fn frame(h: *Harness) ![2]Signal {
    const ui = try h.begin();
    const sigs = try buttons(ui);
    try h.end();
    return sigs;
}

test "core: hover, press, drag, and release on the other box" {
    var h: Harness = .init(null);
    defer h.deinit();
    // a box has no rectangle before its first layout
    _ = try frame(&h);

    try h.moveMouse(50, 15);
    var s = try frame(&h);
    try testing.expect(s[0].hovering() and s[0].mouseOver() and !s[0].pressed());
    try testing.expect(!s[1].hovering() and !s[1].mouseOver());
    try testing.expect(h.state.hotKey().eql(s[0].box.key));

    try h.press(.left);
    s = try frame(&h);
    try testing.expect(s[0].pressed() and s[0].dragging() and !s[0].clicked());
    try testing.expect(h.state.activeKey(.left).eql(s[0].box.key));
    try testing.expectEqual(core.PointF32{ .x = 50, .y = 15 }, h.state.dragStartMouse());

    // held and dragged over the other box, which neither hovers nor takes it
    try h.moveMouse(150, 20);
    s = try frame(&h);
    try testing.expect(s[0].dragging() and !s[0].pressed() and !s[0].mouseOver());
    try testing.expect(!s[1].hovering() and s[1].mouseOver());
    try testing.expectEqual(core.PointF32{ .x = 100, .y = 5 }, h.state.dragDelta());

    // released there: the pressed box is released but not clicked
    try h.release(.left);
    s = try frame(&h);
    try testing.expect(s[0].released() and !s[0].clicked() and !s[0].dragging());
    try testing.expect(!s[1].released() and !s[1].clicked());
    try testing.expect(h.state.activeKey(.left).isZero());

    // the next frame, the box under the mouse is hot
    s = try frame(&h);
    try testing.expect(s[1].hovering() and !s[0].hovering());
}

test "core: click, double click and triple click" {
    var h: Harness = .init(null);
    defer h.deinit();
    _ = try frame(&h);
    try h.moveMouse(150, 15);
    _ = try frame(&h);

    try h.press(.left);
    try h.release(.left);
    var s = try frame(&h);
    try testing.expect(s[1].pressed() and s[1].released() and s[1].clicked());
    try testing.expect(!s[1].doubleClicked() and !s[0].clicked());

    try h.press(.left);
    s = try frame(&h);
    try testing.expect(s[1].doubleClicked() and !s[1].tripleClicked());
    // held after a double click
    s = try frame(&h);
    try testing.expect(s[1].f & core.signal_flag.left_double_dragging != 0);
    try h.release(.left);
    _ = try frame(&h);

    try h.press(.left);
    try h.release(.left);
    s = try frame(&h);
    try testing.expect(s[1].tripleClicked() and s[1].clicked());

    // too late for another double click
    h.now_us += 600000;
    try h.press(.left);
    try h.release(.left);
    s = try frame(&h);
    try testing.expect(s[1].clicked() and !s[1].doubleClicked());

    // a right click
    try h.press(.right);
    try h.release(.right);
    s = try frame(&h);
    try testing.expect(s[1].rightClicked() and !s[1].clicked());
}

/// A column of three buttons 30 tall that navigates its children
/// vertically, as a focused list; their signals.
fn list(ui: *State) !struct { root: *core.Box, sigs: [3]Signal } {
    _ = try ui.setNext(.focus_hot, .on);
    _ = try ui.setNext(.focus_active, .on);
    _ = try ui.setNext(.child_layout_axis, .y);
    _ = try ui.setNext(.pref_width, .px(100, 1));
    _ = try ui.setNext(.pref_height, .childrenSum(1));
    const root = try ui.buildBoxFromString(flag.default_focus_nav_y, "list");
    _ = try ui.push(.parent, root);
    defer _ = ui.pop(.parent);
    var sigs: [3]Signal = undefined;
    for ([_][]const u8{ "a", "b", "c" }, &sigs) |name, *sig| {
        _ = try ui.setNext(.pref_width, .pct(1, 1));
        _ = try ui.setNext(.pref_height, .px(30, 1));
        sig.* = ui.signalFromBox(try ui.buildBoxFromString(flag.clickable | flag.click_to_focus, name));
    }
    return .{ .root = root, .sigs = sigs };
}

fn focusedIndex(sigs: [3]Signal) ?usize {
    var found: ?usize = null;
    for (sigs, 0..) |s, i| if (s.box.has(flag.focus_hot)) {
        if (found != null) return null;
        found = i;
    };
    return found;
}

fn listFrame(h: *Harness) ![3]Signal {
    const ui = try h.begin();
    const l = try list(ui);
    try h.end();
    return l.sigs;
}

test "core: keyboard focus moves with tab, shift+tab, the arrows and clicks" {
    var h: Harness = .init(null);
    defer h.deinit();
    var s = try listFrame(&h);
    try testing.expectEqual(@as(?usize, null), focusedIndex(s));

    try h.push(.{ .kind = .press, .key = .tab });
    s = try listFrame(&h);
    try testing.expectEqual(@as(?usize, 0), focusedIndex(s));

    try h.push(.{ .kind = .navigate, .delta_2s32 = .{ .x = 0, .y = 1 } });
    s = try listFrame(&h);
    try testing.expectEqual(@as(?usize, 1), focusedIndex(s));

    try h.push(.{ .kind = .navigate, .delta_2s32 = .{ .x = 0, .y = 1 }, .flags = ef.explicit_directional });
    s = try listFrame(&h);
    try testing.expectEqual(@as(?usize, 2), focusedIndex(s));

    try h.push(.{ .kind = .press, .key = .tab, .modifiers = core.wm.modifier.shift });
    s = try listFrame(&h);
    try testing.expectEqual(@as(?usize, 1), focusedIndex(s));
    try h.push(.{ .kind = .press, .key = .tab });
    s = try listFrame(&h);
    try testing.expectEqual(@as(?usize, 2), focusedIndex(s));

    // past the last, the walk ends on the reference's nil box: no focus;
    // shift+tab from none goes to the last
    try h.push(.{ .kind = .press, .key = .tab });
    s = try listFrame(&h);
    try testing.expectEqual(@as(?usize, null), focusedIndex(s));
    try h.push(.{ .kind = .press, .key = .tab, .modifiers = core.wm.modifier.shift });
    s = try listFrame(&h);
    try testing.expectEqual(@as(?usize, 2), focusedIndex(s));
    try h.push(.{ .kind = .navigate, .delta_2s32 = .{ .x = 0, .y = -1 } });
    s = try listFrame(&h);
    try testing.expectEqual(@as(?usize, 1), focusedIndex(s));

    // the list navigates vertically only: a move right is not taken
    try h.push(.{ .kind = .navigate, .delta_2s32 = .{ .x = 1, .y = 0 } });
    s = try listFrame(&h);
    try testing.expectEqual(@as(?usize, 1), focusedIndex(s));

    // accept on the focused box clicks it
    try h.push(.{ .kind = .press, .slot = .accept, .key = .@"return" });
    s = try listFrame(&h);
    try testing.expect(s[1].clicked() and s[1].f & core.signal_flag.keyboard_pressed != 0);
    try testing.expect(!s[0].clicked() and !s[2].clicked());

    // a click moves the focus to the box clicked
    try h.moveMouse(50, 75);
    try h.press(.left);
    try h.release(.left);
    s = try listFrame(&h);
    try testing.expect(s[2].clicked());
    s = try listFrame(&h);
    try testing.expectEqual(@as(?usize, 2), focusedIndex(s));
}

test "core: copying the focused box's text, and pasting the clipboard's" {
    var h: Harness = .init(null);
    defer h.deinit();

    // copy: the text of the focused box, for the clipboard
    try h.push(.{ .kind = .edit, .flags = ef.copy | ef.keep_mark });
    var ui = try h.begin();
    // any font that is not the icon font (none here) is copied
    _ = try ui.push(.font, @fromBackingInt(1));
    _ = try ui.setNext(.focus_hot, .on);
    const box = try ui.buildBoxFromString(flag.draw_text | flag.clickable, "copy me##id");
    _ = ui.signalFromBox(box);
    _ = ui.pop(.font);
    try h.end();
    try testing.expectEqualStrings("copy me", h.state.output.clipboard_text orelse "");

    // paste: an event without text takes the clipboard's
    h.clipboard = "pasted";
    try h.push(.{ .kind = .text, .flags = ef.paste });
    ui = try h.begin();
    var it: ?*core.EventNode = null;
    var op: ?core.TxtOp = null;
    while (ui.nextEvent(it)) |n| {
        it = n;
        op = try core.singleLineTxtOpFromEvent(ui.buildArena(), &n.v, "ab", .{ .min = 0, .max = 2 }, 2, 2);
    }
    const got = op orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("pasted", got.replace);
    try h.end();
    try testing.expectEqual(@as(?[]const u8, null), h.state.output.clipboard_text);
}
