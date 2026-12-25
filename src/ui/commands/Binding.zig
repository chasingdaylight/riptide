//! A key with the modifiers held for it, as a command is bound to.
//!
//! After `CFG_Binding` (`src/config/config_bindings.h`),
//! `wm_string_from_modifiers_key` and `wm_codepoint_from_modifiers_and_key`
//! (`src/window_manager/window_manager.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const keys = @import("keys.zig");
const wm = @import("../core/wm.zig");

const Allocator = std.mem.Allocator;
const Key = wm.Key;
const Modifiers = wm.Modifiers;
const modifier = wm.modifier;

const Binding = @This();

key: Key,
modifiers: Modifiers = 0,

pub fn eql(a: Binding, b: Binding) bool {
    return a.key == b.key and a.modifiers == b.modifiers;
}

/// "Ctrl + Shift + Alt + Key", the modifiers held and the key's display
/// name (`wm_string_from_modifiers_key`).
pub fn string(self: Binding, arena: Allocator) Allocator.Error![]u8 {
    return arena.print("{s}{s}{s}{s}", .{
        if (self.modifiers & modifier.ctrl != 0) "Ctrl + " else "",
        if (self.modifiers & modifier.shift != 0) "Shift + " else "",
        if (self.modifiers & modifier.alt != 0) "Alt + " else "",
        keys.displayName(self.key),
    });
}

/// The character the binding types, 0 for none
/// (`wm_codepoint_from_modifiers_and_key`). A digit is one whatever the
/// modifiers, as in the reference; `<` and `>` are on the US layout's
/// keys, which the reference has the other way around.
pub fn codepoint(self: Binding) u21 {
    var result: u21 = 0;
    const k = @backingInt(self.key);
    if (@backingInt(Key.@"0") <= k and k <= @backingInt(Key.@"9")) result = '0' + @as(u21, @intCast(k - @backingInt(Key.@"0")));
    const shift = modifier.shift;
    const map = [_]struct { u21, Key, Modifiers }{
        .{ '\n', .@"return", 0 },    .{ '!', .@"1", shift },         .{ '@', .@"2", shift },
        .{ '#', .@"3", shift },      .{ '$', .@"4", shift },         .{ '%', .@"5", shift },
        .{ '^', .@"6", shift },      .{ '&', .@"7", shift },         .{ '*', .@"8", shift },
        .{ '(', .@"9", shift },      .{ ')', .@"0", shift },         .{ '_', .minus, shift },
        .{ '-', .minus, 0 },         .{ '=', .equal, 0 },            .{ '+', .equal, shift },
        .{ '`', .tick, 0 },          .{ '~', .tick, shift },         .{ '[', .left_bracket, 0 },
        .{ ']', .right_bracket, 0 }, .{ '{', .left_bracket, shift }, .{ '}', .right_bracket, shift },
        .{ '\\', .back_slash, 0 },   .{ '|', .back_slash, shift },   .{ ';', .semicolon, 0 },
        .{ ':', .semicolon, shift }, .{ '\'', .quote, 0 },           .{ '"', .quote, shift },
        .{ '.', .period, 0 },        .{ ',', .comma, 0 },            .{ '<', .comma, shift },
        .{ '>', .period, shift },    .{ '/', .slash, 0 },            .{ '?', .slash, shift },
        .{ ' ', .space, 0 },
    };
    for (map) |e| if (e[1] == self.key and e[2] == self.modifiers) return e[0];
    const letters = "abcdefghijklmnopqrstuvwxyz";
    for (letters) |c| if (keys.fromCfgName(&.{c}) == self.key) {
        if (self.modifiers == 0) return c;
        if (self.modifiers == shift) return std.ascii.toUpper(c);
    };
    return result;
}
