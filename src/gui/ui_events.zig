//! Win32 messages as the interface's events: the keys, buttons, wheel,
//! text and focus of a window's messages, without calling Windows.
//!
//! After `w32_wm_os_key_from_vkey` and the input cases of
//! `w32_wm_wnd_proc` (`src/win32/window_manager/win32_window_manager.c`)
//! and the passthrough of window manager events into interface events
//! (`RD_CmdKind_WMEvent` in `src/raddbg/raddbg_core.c`), commit d33d0a49
//! of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const core = @import("../ui/core/__root__.zig");
const win32 = @import("rstd").win32.everything;

const Key = core.wm.Key;
const Modifiers = core.wm.Modifiers;
const PointF32 = core.PointF32;
const modifier = core.wm.modifier;

/// What a message means to the interface.
pub const Translated = union(enum) {
    /// `string` of a text event points into the caller's buffer.
    event: core.Event,
    /// The window gained (true) or lost the keyboard.
    focus: bool,
};

/// What `message` means, if anything. `modifiers` are those held now,
/// `client_origin` the client area's top left on the screen (for the
/// wheel, whose position is the screen's), and `text` holds a text event's
/// UTF-8; a character of two UTF-16 units comes whole in `wparam`. Timestamps
/// and what a key types (`NativeKey.char`) are the caller's.
pub fn translate(message: u32, wparam: usize, lparam: isize, modifiers: Modifiers, client_origin: PointF32, text: *[4]u8) ?Translated {
    const ev: core.Event = switch (message) {
        win32.WM_LBUTTONDOWN, win32.WM_MBUTTONDOWN, win32.WM_RBUTTONDOWN => .{ .kind = .press, .key = buttonKey(message), .modifiers = modifiers, .pos = lparamPos(lparam) },
        win32.WM_LBUTTONUP, win32.WM_MBUTTONUP, win32.WM_RBUTTONUP => .{ .kind = .release, .key = buttonKey(message), .modifiers = modifiers, .pos = lparamPos(lparam) },
        win32.WM_MOUSEMOVE => .{ .kind = .mouse_move, .modifiers = modifiers, .pos = lparamPos(lparam) },
        win32.WM_MOUSEWHEEL, win32.WM_MOUSEHWHEEL => ev: {
            const wheel: f32 = @floatFromInt(@as(i16, @bitCast(@as(u16, @truncate(wparam >> 16)))));
            const delta: PointF32 = if (message == win32.WM_MOUSEWHEEL) .{ .x = 0, .y = -wheel } else .{ .x = wheel, .y = 0 };
            break :ev .{ .kind = .scroll, .modifiers = modifiers, .pos = lparamPos(lparam).sub(client_origin), .delta_2f32 = delta };
        },
        win32.WM_KEYDOWN, win32.WM_KEYUP, win32.WM_SYSKEYDOWN, win32.WM_SYSKEYUP => ev: {
            const is_down = lparam & (1 << 31) == 0;
            const key = keyFromVkey(wparam);
            var mods = modifiers;
            // a modifier's own key is not modified by itself
            if (key) |k| switch (k) {
                .alt => mods &= ~modifier.alt,
                .ctrl => mods &= ~modifier.ctrl,
                .shift => mods &= ~modifier.shift,
                else => {},
            };
            const repeat = is_down and lparam & (1 << 30) != 0;
            const bits: usize = @bitCast(lparam);
            const native: core.wm.NativeKey = .{ .code = @truncate(wparam), .scan = @truncate(bits >> 16), .extended = bits & (1 << 24) != 0 };
            break :ev .{ .kind = if (is_down) .press else .release, .key = key, .native = native, .modifiers = mods, .is_repeat = repeat };
        },
        win32.WM_CHAR => ev: {
            var character: u21 = std.math.cast(u21, wparam) orelse return null;
            if (!((character >= 32 and character != 127) or character == '\r')) return null;
            if (character == '\r') character = '\n';
            // a lone half of a surrogate pair is not text
            const len = std.unicode.utf8Encode(character, text) catch return null;
            var mods = modifiers;
            if (lparam & (1 << 29) != 0) mods |= modifier.alt;
            break :ev .{ .kind = .text, .modifiers = mods, .string = text[0..len] };
        },
        win32.WM_SETFOCUS => return .{ .focus = true },
        win32.WM_KILLFOCUS => return .{ .focus = false },
        else => return null,
    };
    return .{ .event = ev };
}

fn buttonKey(message: u32) Key {
    return switch (message) {
        win32.WM_LBUTTONDOWN, win32.WM_LBUTTONUP => .left_mouse_button,
        win32.WM_MBUTTONDOWN, win32.WM_MBUTTONUP => .middle_mouse_button,
        else => .right_mouse_button,
    };
}

/// The signed client coordinates in a mouse message's `lparam`.
fn lparamPos(lparam: isize) PointF32 {
    const bits: usize = @bitCast(lparam);
    const x: i16 = @bitCast(@as(u16, @truncate(bits)));
    const y: i16 = @bitCast(@as(u16, @truncate(bits >> 16)));
    return .{ .x = @floatFromInt(x), .y = @floatFromInt(y) };
}

/// The key of a virtual-key code, if it has one (`w32_wm_os_key_from_vkey`).
/// The reference also numbers 0xFD and 0xFE past its last extra key, into
/// other keys; here they have none.
pub fn keyFromVkey(vkey: usize) ?Key {
    const vk: u8 = @truncate(vkey);
    const vkv = struct {
        fn of(k: win32.VIRTUAL_KEY) u8 {
            return @intCast(@backingInt(k));
        }
    }.of;
    if (vk >= 'A' and vk <= 'Z') return letter(vk);
    if (vk >= '0' and vk <= '9') return offset(.@"0", vk - '0');
    if (vk >= vkv(win32.VK_NUMPAD0) and vk <= vkv(win32.VK_NUMPAD9)) return offset(.num0, vk - vkv(win32.VK_NUMPAD0));
    if (vk >= vkv(win32.VK_F1) and vk <= vkv(win32.VK_F24)) return offset(.f1, vk - vkv(win32.VK_F1));
    if (vk >= 0xDF and vk < 0xDF + 30) return offset(.ex0, vk - 0xDF);
    const table = [_]struct { win32.VIRTUAL_KEY, Key }{
        .{ win32.VK_SPACE, .space },        .{ win32.VK_OEM_3, .tick },         .{ win32.VK_OEM_MINUS, .minus },
        .{ win32.VK_OEM_PLUS, .equal },     .{ win32.VK_OEM_4, .left_bracket }, .{ win32.VK_OEM_6, .right_bracket },
        .{ win32.VK_OEM_1, .semicolon },    .{ win32.VK_OEM_7, .quote },        .{ win32.VK_OEM_COMMA, .comma },
        .{ win32.VK_OEM_PERIOD, .period },  .{ win32.VK_OEM_2, .slash },        .{ win32.VK_OEM_5, .back_slash },
        .{ win32.VK_TAB, .tab },            .{ win32.VK_PAUSE, .pause },        .{ win32.VK_ESCAPE, .esc },
        .{ win32.VK_UP, .up },              .{ win32.VK_LEFT, .left },          .{ win32.VK_DOWN, .down },
        .{ win32.VK_RIGHT, .right },        .{ win32.VK_BACK, .backspace },     .{ win32.VK_RETURN, .@"return" },
        .{ win32.VK_DELETE, .delete },      .{ win32.VK_INSERT, .insert },      .{ win32.VK_PRIOR, .page_up },
        .{ win32.VK_NEXT, .page_down },     .{ win32.VK_HOME, .home },          .{ win32.VK_END, .end },
        .{ win32.VK_CAPITAL, .caps_lock },  .{ win32.VK_NUMLOCK, .num_lock },   .{ win32.VK_SCROLL, .scroll_lock },
        .{ win32.VK_APPS, .menu },          .{ win32.VK_CONTROL, .ctrl },       .{ win32.VK_LCONTROL, .ctrl },
        .{ win32.VK_RCONTROL, .ctrl },      .{ win32.VK_SHIFT, .shift },        .{ win32.VK_LSHIFT, .shift },
        .{ win32.VK_RSHIFT, .shift },       .{ win32.VK_MENU, .alt },           .{ win32.VK_LMENU, .alt },
        .{ win32.VK_RMENU, .alt },          .{ win32.VK_DIVIDE, .num_slash },   .{ win32.VK_MULTIPLY, .num_star },
        .{ win32.VK_SUBTRACT, .num_minus }, .{ win32.VK_ADD, .num_plus },       .{ win32.VK_DECIMAL, .num_period },
        // Ctrl+Break
        .{ win32.VK_CANCEL, .pause },
    };
    for (table) |e| if (vkv(e[0]) == vk) return e[1];
    return null;
}

fn offset(first: Key, by: u8) Key {
    return @fromBackingInt(@backingInt(first) + by);
}

/// The letters are not in order among the keys.
fn letter(vk: u8) Key {
    const letters = [_]Key{ .a, .b, .c, .d, .e, .f, .g, .h, .i, .j, .k, .l, .m, .n, .o, .p, .q, .r, .s, .t, .u, .v, .w, .x, .y, .z };
    return letters[vk - 'A'];
}

test {
    _ = @import("_test/ui_events.zig");
}
