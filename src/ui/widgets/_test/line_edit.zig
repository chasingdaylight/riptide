//! Tests: the line edit focused by a double click and by accept, typed
//! into, edited with the text operations, copied from, selected with the
//! mouse, and committed.

const std = @import("std");
const core = @import("../../core/__root__.zig");
const font = @import("rstd").rgl.font.cache;
const fonts = @import("../../core/_test/fonts.zig");
const harness = @import("../../core/_test/harness.zig");
const w = @import("../__root__.zig");

const testing = std.testing;
const ef = core.event_flag;
const flag = core.box_flag;
const Harness = harness.Harness;
const Signal = core.Signal;

/// One frame: a focused column that navigates its children, holding the
/// line edit at 0, 0, 200 by 30.
fn frame(h: *Harness, edit: *w.Edit, sans: ?font.Tag) !Signal {
    const ui = try h.begin();
    _ = try ui.push(.font, sans);
    defer _ = ui.pop(.font);
    _ = try ui.push(.font_size, 14);
    defer _ = ui.pop(.font_size);
    _ = try ui.push(.focus_hot, .on);
    defer _ = ui.pop(.focus_hot);
    _ = try ui.push(.focus_active, .on);
    defer _ = ui.pop(.focus_active);
    _ = try ui.setNext(.child_layout_axis, .y);
    _ = try ui.setNext(.pref_width, .px(200, 1));
    _ = try ui.setNext(.pref_height, .childrenSum(1));
    const nav = try ui.buildBoxFromString(flag.default_focus_nav_y, "form");
    _ = try ui.push(.parent, nav);
    _ = try ui.setNext(.pref_width, .px(200, 1));
    _ = try ui.setNext(.pref_height, .px(30, 1));
    const sig = try w.lineEdit(ui, edit, "hello", "name##field");
    _ = ui.pop(.parent);
    try h.end();
    return sig;
}

fn focused(sig: Signal) bool {
    return sig.box.has(flag.clip);
}

fn text(h: *Harness, s: []const u8) !void {
    try h.push(.{ .kind = .text, .string = s });
}

fn key(h: *Harness, kind: core.EventKind, dx: i32, unit: core.DeltaUnit, flags: core.EventFlags) !void {
    try h.push(.{ .kind = kind, .delta_2s32 = .{ .x = dx, .y = 0 }, .delta_unit = unit, .flags = flags });
}

test "widgets: a line edit shows its value until double-clicked, then edits it" {
    var h: Harness = .init(null);
    defer h.deinit();
    var buf: [16]u8 = undefined;
    var edit: w.Edit = .{ .buffer = &buf };

    var sig = try frame(&h, &edit, null);
    try testing.expect(!focused(sig));
    const shown = sig.box.first orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("hello", shown.displayString());

    // a double click copies the value in, all of it selected
    try h.moveMouse(50, 15);
    try h.press(.left);
    try h.release(.left);
    try h.press(.left);
    try h.release(.left);
    sig = try frame(&h, &edit, null);
    try testing.expect(sig.doubleClicked());
    try testing.expectEqualStrings("hello", edit.text());
    try testing.expectEqual(@as(u64, 5), edit.cursor);
    try testing.expectEqual(@as(u64, 0), edit.mark);
    sig = try frame(&h, &edit, null);
    try testing.expect(focused(sig));
    const editstr = sig.box.first orelse return error.TestUnexpectedResult;
    try testing.expect(editstr.custom_draw != null);

    // typing replaces the selection, then inserts
    try text(&h, "x");
    try text(&h, "yz");
    sig = try frame(&h, &edit, null);
    try testing.expectEqualStrings("xyz", edit.text());
    try testing.expectEqual(@as(u64, 3), edit.cursor);

    // left, then backspace
    try key(&h, .navigate, -1, .char, 0);
    try key(&h, .edit, -1, .char, ef.delete | ef.zero_delta_on_select);
    sig = try frame(&h, &edit, null);
    try testing.expectEqualStrings("xz", edit.text());
    try testing.expectEqual(@as(u64, 1), edit.cursor);

    // select all and copy: to the frame's clipboard output
    try key(&h, .navigate, -1, .whole, 0);
    try key(&h, .navigate, 1, .whole, ef.keep_mark);
    try key(&h, .edit, 0, .char, ef.copy | ef.keep_mark);
    sig = try frame(&h, &edit, null);
    try testing.expectEqualStrings("xz", h.state.output.clipboard_text orelse "");
    try testing.expectEqual(@as(u64, 2), edit.cursor);
    try testing.expectEqual(@as(u64, 0), edit.mark);

    // cut: the selection is copied, then deleted
    try key(&h, .edit, 0, .char, ef.copy | ef.delete);
    sig = try frame(&h, &edit, null);
    try testing.expectEqualStrings("xz", h.state.output.clipboard_text orelse "");
    try testing.expectEqualStrings("", edit.text());

    // accept commits and gives up the focus
    try text(&h, "done");
    try h.push(.{ .kind = .press, .slot = .accept, .key = .@"return" });
    sig = try frame(&h, &edit, null);
    try testing.expect(sig.committed());
    try testing.expectEqualStrings("done", edit.text());
    sig = try frame(&h, &edit, null);
    try testing.expect(!focused(sig));

    // still focus hot: accept starts editing again, from the value
    try h.push(.{ .kind = .press, .slot = .accept, .key = .@"return" });
    sig = try frame(&h, &edit, null);
    try testing.expect(!sig.committed());
    try testing.expectEqualStrings("hello", edit.text());
    sig = try frame(&h, &edit, null);
    try testing.expect(focused(sig));
}

test "widgets: a line edit drops what its buffer cannot hold" {
    var h: Harness = .init(null);
    defer h.deinit();
    var buf: [4]u8 = undefined;
    var edit: w.Edit = .{ .buffer = &buf };
    _ = try frame(&h, &edit, null);
    try h.moveMouse(50, 15);
    try h.press(.left);
    try h.release(.left);
    try h.press(.left);
    try h.release(.left);
    _ = try frame(&h, &edit, null);
    try testing.expectEqualStrings("hell", edit.text());
    try key(&h, .navigate, 1, .whole, 0);
    try text(&h, "o!");
    _ = try frame(&h, &edit, null);
    try testing.expectEqualStrings("hell", edit.text());
}

test "widgets: a drag over a focused line edit selects" {
    var cache: font.Cache = .init(testing.allocator);
    defer cache.deinit();
    const sans = try fonts.open(&cache, fonts.segoe);
    var h: Harness = .init(&cache);
    defer h.deinit();
    var buf: [16]u8 = undefined;
    var edit: w.Edit = .{ .buffer = &buf };
    _ = try frame(&h, &edit, sans);
    try h.moveMouse(50, 15);
    try h.press(.left);
    try h.release(.left);
    try h.press(.left);
    try h.release(.left);
    _ = try frame(&h, &edit, sans);
    // until the view, scrolled while the box had no size, settles
    for (0..8) |_| _ = try frame(&h, &edit, sans);

    try h.moveMouse(1, 15);
    try h.press(.left);
    var sig = try frame(&h, &edit, sans);
    try testing.expect(sig.pressed());
    try testing.expectEqual(@as(u64, 0), edit.mark);
    try testing.expectEqual(@as(u64, 0), edit.cursor);
    try h.moveMouse(190, 15);
    sig = try frame(&h, &edit, sans);
    try testing.expect(sig.dragging());
    try testing.expectEqual(@as(u64, 0), edit.mark);
    try testing.expectEqual(@as(u64, 5), edit.cursor);
    try h.release(.left);
    _ = try frame(&h, &edit, sans);
    try text(&h, "J");
    _ = try frame(&h, &edit, sans);
    try testing.expectEqualStrings("J", edit.text());
}
