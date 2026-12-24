//! Tests: Win32 messages translated into the interface's events.

const std = @import("std");
const core = @import("../../ui/core/__root__.zig");
const ui_events = @import("../ui_events.zig");
const win32 = @import("rstd").win32.everything;

const testing = std.testing;
const modifier = core.wm.modifier;
const translate = ui_events.translate;

/// The `lparam` of a mouse message at (x, y).
fn at(x: i16, y: i16) isize {
    const bits = @as(u32, @as(u16, @bitCast(y))) << 16 | @as(u16, @bitCast(x));
    return @intCast(bits);
}

/// The event of a message; its text is good until the next one's.
fn event(message: u32, wparam: usize, lparam: isize, mods: core.wm.Modifiers) !core.Event {
    const kept = struct {
        var text: [4]u8 = undefined;
    };
    const t = translate(message, wparam, lparam, mods, .{ .x = 100, .y = 50 }, &kept.text) orelse return error.TestUnexpectedResult;
    return switch (t) {
        .event => |e| e,
        .focus => error.TestUnexpectedResult,
    };
}

test "ui_events: buttons press and release at their client position" {
    const down = try event(win32.WM_LBUTTONDOWN, 1, at(12, -3), modifier.shift);
    try testing.expectEqual(core.EventKind.press, down.kind);
    try testing.expectEqual(@as(?core.wm.Key, .left_mouse_button), down.key);
    try testing.expectEqual(core.PointF32{ .x = 12, .y = -3 }, down.pos);
    try testing.expectEqual(modifier.shift, down.modifiers);
    const up = try event(win32.WM_RBUTTONUP, 0, at(5, 6), 0);
    try testing.expectEqual(core.EventKind.release, up.kind);
    try testing.expectEqual(@as(?core.wm.Key, .right_mouse_button), up.key);
    const mid = try event(win32.WM_MBUTTONDOWN, 0, at(0, 0), 0);
    try testing.expectEqual(@as(?core.wm.Key, .middle_mouse_button), mid.key);
    const move = try event(win32.WM_MOUSEMOVE, 0, at(300, 200), 0);
    try testing.expectEqual(core.EventKind.mouse_move, move.kind);
    try testing.expectEqual(core.PointF32{ .x = 300, .y = 200 }, move.pos);
}

test "ui_events: the wheel scrolls down for a turn toward the user, at the client position" {
    // 120 away from the user, at screen (130, 90)
    const up = try event(win32.WM_MOUSEWHEEL, 120 << 16, at(130, 90), 0);
    try testing.expectEqual(core.EventKind.scroll, up.kind);
    try testing.expectEqual(core.PointF32{ .x = 0, .y = -120 }, up.delta_2f32);
    try testing.expectEqual(core.PointF32{ .x = 30, .y = 40 }, up.pos);
    const toward: u16 = @bitCast(@as(i16, -240));
    const down = try event(win32.WM_MOUSEWHEEL, @as(usize, toward) << 16, at(130, 90), 0);
    try testing.expectEqual(core.PointF32{ .x = 0, .y = 240 }, down.delta_2f32);
    const right = try event(win32.WM_MOUSEHWHEEL, 120 << 16, at(130, 90), 0);
    try testing.expectEqual(core.PointF32{ .x = 120, .y = 0 }, right.delta_2f32);
}

test "ui_events: keys press and release, a modifier not modified by itself" {
    const a = try event(win32.WM_KEYDOWN, 'A', 1, modifier.ctrl);
    try testing.expectEqual(core.EventKind.press, a.kind);
    try testing.expectEqual(@as(?core.wm.Key, .a), a.key);
    try testing.expectEqual(modifier.ctrl, a.modifiers);
    // bit 31: the key is going up
    const a_up = try event(win32.WM_KEYUP, 'A', @bitCast(@as(usize, 0xC000_0001)), 0);
    try testing.expectEqual(core.EventKind.release, a_up.kind);
    const ctrl = try event(win32.WM_KEYDOWN, @backingInt(win32.VK_CONTROL), 1, modifier.ctrl | modifier.shift);
    try testing.expectEqual(@as(?core.wm.Key, .ctrl), ctrl.key);
    try testing.expectEqual(modifier.shift, ctrl.modifiers);
    const f10 = try event(win32.WM_SYSKEYDOWN, @backingInt(win32.VK_F10), 1, 0);
    try testing.expectEqual(@as(?core.wm.Key, .f10), f10.key);
    // the scan code in bits 16 to 23 and the extended key's bit 24
    const right = try event(win32.WM_KEYDOWN, @backingInt(win32.VK_CONTROL), 0x011D_0001, 0);
    try testing.expectEqual(@as(?core.wm.NativeKey, .{ .code = 0x11, .scan = 0x1d, .extended = true }), right.native);
}

test "ui_events: virtual keys map as the reference's table" {
    const k = ui_events.keyFromVkey;
    try testing.expectEqual(@as(?core.wm.Key, .z), k('Z'));
    try testing.expectEqual(@as(?core.wm.Key, .@"7"), k('7'));
    try testing.expectEqual(@as(?core.wm.Key, .num3), k(@backingInt(win32.VK_NUMPAD3)));
    try testing.expectEqual(@as(?core.wm.Key, .f24), k(@backingInt(win32.VK_F24)));
    try testing.expectEqual(@as(?core.wm.Key, .@"return"), k(@backingInt(win32.VK_RETURN)));
    try testing.expectEqual(@as(?core.wm.Key, .back_slash), k(@backingInt(win32.VK_OEM_5)));
    try testing.expectEqual(@as(?core.wm.Key, .ex0), k(0xDF));
    try testing.expectEqual(@as(?core.wm.Key, .ex29), k(0xDF + 29));
    try testing.expectEqual(@as(?core.wm.Key, null), k(0xFD));
    try testing.expectEqual(@as(?core.wm.Key, null), k(0x07));
}

test "ui_events: characters are text, carriage return a new line, controls nothing" {
    const e = try event(win32.WM_CHAR, 0xe9, 0, 0);
    try testing.expectEqual(core.EventKind.text, e.kind);
    try testing.expectEqualStrings("\u{e9}", e.string);
    const cr = try event(win32.WM_CHAR, '\r', 1 << 29, 0);
    try testing.expectEqualStrings("\n", cr.string);
    try testing.expectEqual(modifier.alt, cr.modifiers);
    // both halves of a character, as the window joins them
    const face = try event(win32.WM_CHAR, 0x1f600, 0, 0);
    try testing.expectEqualStrings("\u{1f600}", face.string);
    var text: [4]u8 = undefined;
    try testing.expectEqual(@as(?ui_events.Translated, null), translate(win32.WM_CHAR, 8, 0, 0, .zero, &text));
    try testing.expectEqual(@as(?ui_events.Translated, null), translate(win32.WM_CHAR, 127, 0, 0, .zero, &text));
    try testing.expectEqual(@as(?ui_events.Translated, null), translate(win32.WM_CHAR, 0xD800, 0, 0, .zero, &text));
}

test "ui_events: focus comes and goes, other messages mean nothing" {
    var text: [4]u8 = undefined;
    try testing.expectEqual(@as(?ui_events.Translated, .{ .focus = true }), translate(win32.WM_SETFOCUS, 0, 0, 0, .zero, &text));
    try testing.expectEqual(@as(?ui_events.Translated, .{ .focus = false }), translate(win32.WM_KILLFOCUS, 0, 0, 0, .zero, &text));
    try testing.expectEqual(@as(?ui_events.Translated, null), translate(win32.WM_PAINT, 0, 0, 0, .zero, &text));
}
