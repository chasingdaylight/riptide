//! What a window's messages are to the interface, with what Windows is
//! asked beside them: the modifiers held, the time, the character a key
//! types. `ui_events.zig` reads the messages themselves.

const std = @import("std");
const rstd = @import("rstd");
const ui = @import("../ui/__root__.zig");
const line = @import("table.zig");
const ui_events = @import("ui_events.zig");

const core = ui.core;
const win32 = rstd.win32.everything;
const Allocator = std.mem.Allocator;

/// What is kept from one message for a later one.
pub const Keys = struct {
    /// The first half of a character of two UTF-16 units, whose messages
    /// come one after another.
    high_surrogate: ?u16 = null,
    /// What each key typed when it was pressed, by virtual-key code, for
    /// its release.
    typed: [256]u16 = @splat(0),

    /// Queues in `input` what the message is, if anything.
    pub fn message(self: *Keys, input: *ui.Input, hwnd: win32.HWND, msg: u32, wparam: win32.WPARAM, lparam: win32.LPARAM) Allocator.Error!line.Outcome {
        if (msg == win32.WM_MOUSELEAVE) {
            try push(input, .{ .kind = .mouse_move, .pos = ui.Input.nowhere });
            return .taken;
        }
        var char = wparam;
        if (msg == win32.WM_CHAR) {
            const unit: u16 = @truncate(wparam);
            const high = self.high_surrogate;
            self.high_surrogate = if (std.unicode.utf16IsHighSurrogate(unit)) unit else null;
            if (self.high_surrogate != null) return .held;
            if (high) |h| char = std.unicode.utf16DecodeSurrogatePair(&.{ h, unit }) catch wparam;
        }
        var text: [4]u8 = undefined;
        switch (ui_events.translate(msg, char, lparam, modifiers(input), clientOrigin(hwnd), &text) orelse return .passed) {
            .event => |ev| {
                var e = ev;
                if (e.native) |*n| self.nativeState(hwnd, n, e.kind == .press);
                try push(input, e);
            },
            .focus => |f| input.setFocused(f),
        }
        return .taken;
    }

    /// What a key's message does not say: the character it types, whose message
    /// is the next one in the queue (`TranslateMessage`), and the modifiers'
    /// sides and locks.
    fn nativeState(self: *Keys, hwnd: win32.HWND, n: *core.wm.NativeKey, press: bool) void {
        if (press) {
            var after: win32.MSG = undefined;
            const has = win32.PeekMessageW(&after, hwnd, win32.WM_KEYFIRST, win32.WM_KEYLAST, win32.PM_NOREMOVE) != 0;
            self.typed[n.code] = if (has and (after.message == win32.WM_CHAR or after.message == win32.WM_SYSCHAR)) @truncate(after.wParam) else 0;
        }
        n.char = self.typed[n.code];
        n.right_ctrl = win32.GetKeyState(@backingInt(win32.VK_RCONTROL)) < 0;
        n.right_alt = win32.GetKeyState(@backingInt(win32.VK_RMENU)) < 0;
        n.caps_lock = win32.GetKeyState(@backingInt(win32.VK_CAPITAL)) & 1 != 0;
        n.num_lock = win32.GetKeyState(@backingInt(win32.VK_NUMLOCK)) & 1 != 0;
    }
};

fn push(input: *ui.Input, ev: core.Event) Allocator.Error!void {
    var e = ev;
    e.timestamp_us = nowUs();
    try input.push(e);
}

pub fn modifiers(input: *const ui.Input) core.wm.Modifiers {
    const m = core.wm.modifier;
    var out: core.wm.Modifiers = 0;
    if (win32.GetKeyState(@backingInt(win32.VK_CONTROL)) < 0) out |= m.ctrl;
    if (win32.GetKeyState(@backingInt(win32.VK_SHIFT)) < 0) out |= m.shift;
    if (win32.GetKeyState(@backingInt(win32.VK_MENU)) < 0) out |= m.alt;
    // and those pressed through messages, which Windows does not count when posted
    return out | input.modifiers;
}

fn clientOrigin(hwnd: win32.HWND) core.PointF32 {
    var p: win32.POINT = .{ .x = 0, .y = 0 };
    _ = win32.ClientToScreen(hwnd, &p);
    return .{ .x = @floatFromInt(p.x), .y = @floatFromInt(p.y) };
}

pub fn nowUs() u64 {
    var t: win32.LARGE_INTEGER = undefined;
    var f: win32.LARGE_INTEGER = undefined;
    _ = win32.QueryPerformanceCounter(&t);
    _ = win32.QueryPerformanceFrequency(&f);
    const ticks: u64 = @intCast(t.QuadPart);
    const per_s: u64 = @intCast(f.QuadPart);
    return ticks / per_s * std.time.us_per_s + ticks % per_s * std.time.us_per_s / per_s;
}

pub fn cursorName(c: core.wm.Cursor) [*:0]align(1) const u16 {
    return switch (c) {
        .pointer => win32.IDC_ARROW,
        .i_bar => win32.IDC_IBEAM,
        .left_right => win32.IDC_SIZEWE,
        .up_down => win32.IDC_SIZENS,
        .down_right => win32.IDC_SIZENWSE,
        .up_right => win32.IDC_SIZENESW,
        .up_down_left_right => win32.IDC_SIZEALL,
        .hand_point => win32.IDC_HAND,
        .disabled => win32.IDC_NO,
    };
}
