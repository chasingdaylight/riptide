//! The window's keys as a terminal's input: while a Terminal tab has the
//! keyboard, its presses and typed text go to the shell, as xterm sends
//! them, before they can run commands. Left to the interface: presses with
//! Ctrl and Shift together and with Alt alone (the palette, the menus),
//! the paste keys (Ctrl+V, Shift+Insert), Ctrl+C while text is selected
//! (the copy key, as in Windows Terminal), and releases.
const std = @import("std");
const vt = @import("rstd").vt;
const ui = @import("../../ui/__root__.zig");

const Allocator = std.mem.Allocator;
const core = ui.core;
const Key = core.wm.Key;
const modifier = core.wm.modifier;

/// Eats the events of `events` that go to the shell, appending their bytes
/// to `out`; `modes` are the screen's, and `selected` whether it has a
/// selection. `enter` is set by a Return.
pub fn take(gpa: Allocator, events: *core.EventList, modes: vt.Screen.Modes, selected: bool, out: *std.ArrayList(u8), enter: *bool) Allocator.Error!void {
    var it = events.next(null);
    while (it) |n| : (it = events.next(n)) {
        const ev = n.v;
        switch (ev.kind) {
            .text => {
                // Return comes as its press
                if (!std.mem.eql(u8, ev.string, "\n")) try out.appendSlice(gpa, ev.string);
                events.eat(n);
            },
            .press => {
                const key = ev.key orelse continue;
                if (!forShell(key, ev.modifiers, selected)) continue;
                var buf: [16]u8 = undefined;
                const mods: vt.keys.Mods = .{
                    .shift = ev.modifiers & modifier.shift != 0,
                    .alt = ev.modifiers & modifier.alt != 0,
                    .ctrl = ev.modifiers & modifier.ctrl != 0,
                };
                if (special(key)) |k| {
                    if (k == .enter) enter.* = true;
                    try out.appendSlice(gpa, vt.keys.encode(&buf, k, mods, modes));
                } else if (mods.ctrl or mods.alt) {
                    // Ctrl or Alt with a key that types a character
                    const plain: ui.commands.Binding = .{ .key = key, .modifiers = ev.modifiers & modifier.shift };
                    const c = plain.codepoint();
                    if (c != 0) try out.appendSlice(gpa, vt.keys.encodeChar(&buf, c, mods));
                    // Windows types a space for Ctrl+Space too
                    if (key == .space) _ = ui.commands.eat.text(events, ' ');
                }
                // a key that types text without Ctrl or Alt sends it as its text event
                events.eat(n);
            },
            else => {},
        }
    }
}

/// Whether a press of `key` with `mods` goes to the shell.
fn forShell(key: Key, mods: core.wm.Modifiers, selected: bool) bool {
    switch (key) {
        .ctrl, .shift, .alt, .menu, .left_mouse_button, .middle_mouse_button, .right_mouse_button => return false,
        else => {},
    }
    const ctrl = mods & modifier.ctrl != 0;
    const shift = mods & modifier.shift != 0;
    const alt = mods & modifier.alt != 0;
    if (ctrl and shift) return false;
    if (alt and !ctrl) return false;
    // Ctrl and Alt together are AltGr, whose characters come as text
    if (alt and ctrl) return special(key) != null;
    if (ctrl and !shift and key == .v) return false;
    if (ctrl and !shift and key == .c and selected) return false;
    if (shift and !ctrl and key == .insert) return false;
    return true;
}

/// The terminal's key for `key`, if it is not one that types a character.
fn special(key: Key) ?vt.keys.Key {
    return switch (key) {
        .up => .up,
        .down => .down,
        .left => .left,
        .right => .right,
        .home => .home,
        .end => .end,
        .insert => .insert,
        .delete => .delete,
        .page_up => .page_up,
        .page_down => .page_down,
        .@"return" => .enter,
        .backspace => .backspace,
        .tab => .tab,
        .esc => .escape,
        .f1 => .f1,
        .f2 => .f2,
        .f3 => .f3,
        .f4 => .f4,
        .f5 => .f5,
        .f6 => .f6,
        .f7 => .f7,
        .f8 => .f8,
        .f9 => .f9,
        .f10 => .f10,
        .f11 => .f11,
        .f12 => .f12,
        else => null,
    };
}

/// Pasted text as the shell takes it: line breaks as Return, inside
/// bracketed-paste marks if the program asked for them.
pub fn paste(gpa: Allocator, text: []const u8, modes: vt.Screen.Modes, out: *std.ArrayList(u8)) Allocator.Error!void {
    if (modes.bracketed_paste) try out.appendSlice(gpa, "\x1b[200~");
    var i: usize = 0;
    while (i < text.len) : (i += 1) {
        const c = text[i];
        if (c == '\r' and i + 1 < text.len and text[i + 1] == '\n') continue;
        // the end mark inside the text would end the paste early
        if (c == 0x1b) continue;
        try out.append(gpa, if (c == '\n') '\r' else c);
    }
    if (modes.bracketed_paste) try out.appendSlice(gpa, "\x1b[201~");
}
