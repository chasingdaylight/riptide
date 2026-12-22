//! The keys' names: the one shown to a person and the one the config text
//! uses.
//!
//! After `WM_KeyTable` (`src/window_manager/window_manager.mdesk`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const wm = @import("../core/wm.zig");

const Key = wm.Key;

/// A key, its display name and its config name, in the keys' order.
const table = [_]struct { Key, []const u8, []const u8 }{
    .{ .esc, "Escape", "esc" },
    .{ .f1, "F1", "f1" },
    .{ .f2, "F2", "f2" },
    .{ .f3, "F3", "f3" },
    .{ .f4, "F4", "f4" },
    .{ .f5, "F5", "f5" },
    .{ .f6, "F6", "f6" },
    .{ .f7, "F7", "f7" },
    .{ .f8, "F8", "f8" },
    .{ .f9, "F9", "f9" },
    .{ .f10, "F10", "f10" },
    .{ .f11, "F11", "f11" },
    .{ .f12, "F12", "f12" },
    .{ .f13, "F13", "f13" },
    .{ .f14, "F14", "f14" },
    .{ .f15, "F15", "f15" },
    .{ .f16, "F16", "f16" },
    .{ .f17, "F17", "f17" },
    .{ .f18, "F18", "f18" },
    .{ .f19, "F19", "f19" },
    .{ .f20, "F20", "f20" },
    .{ .f21, "F21", "f21" },
    .{ .f22, "F22", "f22" },
    .{ .f23, "F23", "f23" },
    .{ .f24, "F24", "f24" },
    .{ .tick, "Tick", "tick" },
    .{ .@"0", "0", "0" },
    .{ .@"1", "1", "1" },
    .{ .@"2", "2", "2" },
    .{ .@"3", "3", "3" },
    .{ .@"4", "4", "4" },
    .{ .@"5", "5", "5" },
    .{ .@"6", "6", "6" },
    .{ .@"7", "7", "7" },
    .{ .@"8", "8", "8" },
    .{ .@"9", "9", "9" },
    .{ .minus, "Minus", "minus" },
    .{ .equal, "Equal", "equal" },
    .{ .backspace, "Backspace", "backspace" },
    .{ .tab, "Tab", "tab" },
    .{ .q, "Q", "q" },
    .{ .w, "W", "w" },
    .{ .e, "E", "e" },
    .{ .r, "R", "r" },
    .{ .t, "T", "t" },
    .{ .y, "Y", "y" },
    .{ .u, "U", "u" },
    .{ .i, "I", "i" },
    .{ .o, "O", "o" },
    .{ .p, "P", "p" },
    .{ .left_bracket, "Left Bracket", "left_bracket" },
    .{ .right_bracket, "Right Bracket", "right_bracket" },
    .{ .back_slash, "Back Slash", "backslash" },
    .{ .caps_lock, "Caps Lock", "caps_lock" },
    .{ .a, "A", "a" },
    .{ .s, "S", "s" },
    .{ .d, "D", "d" },
    .{ .f, "F", "f" },
    .{ .g, "G", "g" },
    .{ .h, "H", "h" },
    .{ .j, "J", "j" },
    .{ .k, "K", "k" },
    .{ .l, "L", "l" },
    .{ .semicolon, "Semicolon", "semicolon" },
    .{ .quote, "Quote", "quote" },
    .{ .@"return", "Return", "return" },
    .{ .shift, "Shift", "shift" },
    .{ .z, "Z", "z" },
    .{ .x, "X", "x" },
    .{ .c, "C", "c" },
    .{ .v, "V", "v" },
    .{ .b, "B", "b" },
    .{ .n, "N", "n" },
    .{ .m, "M", "m" },
    .{ .comma, "Comma", "comma" },
    .{ .period, "Period", "period" },
    .{ .slash, "Slash", "slash" },
    .{ .ctrl, "Ctrl", "ctrl" },
    .{ .alt, "Alt", "alt" },
    .{ .space, "Space", "space" },
    .{ .menu, "Menu", "menu" },
    .{ .scroll_lock, "Scroll Lock", "scroll_lock" },
    .{ .pause, "Pause", "pause" },
    .{ .insert, "Insert", "insert" },
    .{ .home, "Home", "home" },
    .{ .page_up, "Page Up", "page_up" },
    .{ .delete, "Delete", "delete" },
    .{ .end, "End", "end" },
    .{ .page_down, "Page Down", "page_down" },
    .{ .up, "Up", "up" },
    .{ .left, "Left", "left" },
    .{ .down, "Down", "down" },
    .{ .right, "Right", "right" },
    .{ .ex0, "Ex0", "ex0" },
    .{ .ex1, "Ex1", "ex1" },
    .{ .ex2, "Ex2", "ex2" },
    .{ .ex3, "Ex3", "ex3" },
    .{ .ex4, "Ex4", "ex4" },
    .{ .ex5, "Ex5", "ex5" },
    .{ .ex6, "Ex6", "ex6" },
    .{ .ex7, "Ex7", "ex7" },
    .{ .ex8, "Ex8", "ex8" },
    .{ .ex9, "Ex9", "ex9" },
    .{ .ex10, "Ex10", "ex10" },
    .{ .ex11, "Ex11", "ex11" },
    .{ .ex12, "Ex12", "ex12" },
    .{ .ex13, "Ex13", "ex13" },
    .{ .ex14, "Ex14", "ex14" },
    .{ .ex15, "Ex15", "ex15" },
    .{ .ex16, "Ex16", "ex16" },
    .{ .ex17, "Ex17", "ex17" },
    .{ .ex18, "Ex18", "ex18" },
    .{ .ex19, "Ex19", "ex19" },
    .{ .ex20, "Ex20", "ex20" },
    .{ .ex21, "Ex21", "ex21" },
    .{ .ex22, "Ex22", "ex22" },
    .{ .ex23, "Ex23", "ex23" },
    .{ .ex24, "Ex24", "ex24" },
    .{ .ex25, "Ex25", "ex25" },
    .{ .ex26, "Ex26", "ex26" },
    .{ .ex27, "Ex27", "ex27" },
    .{ .ex28, "Ex28", "ex28" },
    .{ .ex29, "Ex29", "ex29" },
    .{ .num_lock, "Num Lock", "num_lock" },
    .{ .num_slash, "Numpad Slash", "numpad_slash" },
    .{ .num_star, "Numpad Star", "numpad_star" },
    .{ .num_minus, "Numpad Minus", "numpad_minus" },
    .{ .num_plus, "Numpad Plus", "numpad_plus" },
    .{ .num_period, "Numpad Period", "numpad_period" },
    .{ .num0, "Numpad 0", "numpad_0" },
    .{ .num1, "Numpad 1", "numpad_1" },
    .{ .num2, "Numpad 2", "numpad_2" },
    .{ .num3, "Numpad 3", "numpad_3" },
    .{ .num4, "Numpad 4", "numpad_4" },
    .{ .num5, "Numpad 5", "numpad_5" },
    .{ .num6, "Numpad 6", "numpad_6" },
    .{ .num7, "Numpad 7", "numpad_7" },
    .{ .num8, "Numpad 8", "numpad_8" },
    .{ .num9, "Numpad 9", "numpad_9" },
    .{ .left_mouse_button, "Left Mouse Button", "left_mouse" },
    .{ .middle_mouse_button, "Middle Mouse Button", "middle_mouse" },
    .{ .right_mouse_button, "Right Mouse Button", "right_mouse" },
};

comptime {
    for (table, 0..) |e, i| std.debug.assert(@backingInt(e[0]) == i);
    std.debug.assert(table.len == @typeInfo(Key).@"enum".field_names.len);
}

/// What a person is shown for `key` (`wm_key_display_name_table`).
pub fn displayName(key: Key) []const u8 {
    return table[@backingInt(key)][1];
}

/// What the config text calls `key` (`wm_key_cfg_name_table`).
pub fn cfgName(key: Key) []const u8 {
    return table[@backingInt(key)][2];
}

/// The key the config text names `name`, in any case.
pub fn fromCfgName(name: []const u8) ?Key {
    for (table) |e| if (std.ascii.eqlIgnoreCase(e[2], name)) return e[0];
    return null;
}
