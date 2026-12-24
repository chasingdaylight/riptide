//! The window's keys as a terminal's input: while a Terminal tab has the
//! keyboard, its presses, releases and typed text go to the shell, before
//! they can run commands, as libghostty-vt's key encoder makes them from
//! the modes the program set (`rstd.vt.keys`: xterm's, modifyOtherKeys,
//! the Kitty keyboard protocol), or as Windows' key records, with the codes
//! the window's messages gave, when the console host asks for them
//! (win32-input-mode, #521). Left to the interface: presses with Ctrl
//! and Shift together and with Alt alone (the palette, the menus), the
//! paste keys (Ctrl+V, Shift+Insert), and Ctrl+C while text is selected
//! (the copy key, as in Windows Terminal).
const std = @import("std");
const vt = @import("rstd").vt;
const ui = @import("../../ui/__root__.zig");

const Allocator = std.mem.Allocator;
const core = ui.core;
const Key = core.wm.Key;
const modifier = core.wm.modifier;

/// What was among the events the shell got.
pub const Seen = struct {
    /// A Return.
    enter: bool = false,
    /// A key pressed, other than a modifier alone, or text.
    typed: bool = false,
};

/// Eats the events of `events` that go to the shell of `screen`, appending
/// their bytes to `out`; `selected` is whether it has a selection.
pub fn take(gpa: Allocator, events: *core.EventList, screen: *vt.Screen, selected: bool, out: *std.ArrayList(u8), seen: *Seen) Allocator.Error!void {
    var it = events.next(null);
    while (it) |n| : (it = events.next(n)) {
        const ev = n.v;
        switch (ev.kind) {
            .text => {
                // Return comes as its press; text no key came with, as an
                // input method's, is sent as it is
                if (!std.mem.eql(u8, ev.string, "\n")) try out.appendSlice(gpa, ev.string);
                seen.typed = true;
                events.eat(n);
            },
            .press, .release => {
                if (screen.takesKeyRecords()) if (ev.native) |native| {
                    try record(gpa, events, n, native, screen, selected, out, seen);
                    continue;
                };
                const key = ev.key orelse continue;
                if (!forShell(key, ev.modifiers, selected)) continue;
                events.eat(n);
                const mods: vt.keys.Mods = .{
                    .shift = ev.modifiers & modifier.shift != 0,
                    .alt = ev.modifiers & modifier.alt != 0,
                    .ctrl = ev.modifiers & modifier.ctrl != 0,
                };
                const plain: ui.commands.Binding = .{ .key = key, .modifiers = 0 };
                const unshifted = plain.codepoint();
                var kev: vt.keys.Event = .{
                    .action = if (ev.kind == .release) .release else if (ev.is_repeat) .repeat else .press,
                    .key = vtKey(key),
                    .mods = mods,
                    .unshifted = if (unshifted == '\n') 0 else unshifted,
                };
                var char_buf: [4]u8 = undefined;
                if (ev.kind == .press) {
                    seen.typed = true;
                    if (key == .@"return") seen.enter = true;
                    // the text a key typed comes after it, sent with it
                    if (typesText(key, mods)) {
                        const t = nextText(events, n) orelse continue;
                        kev.text = t.v.string;
                        events.eat(t);
                    } else if (mods.ctrl) {
                        // with Ctrl, the character it types without it, as the encoder takes it
                        const typed: ui.commands.Binding = .{ .key = key, .modifiers = ev.modifiers & modifier.shift };
                        const c = typed.codepoint();
                        if (c != 0 and c != '\n') kev.text = char_buf[0 .. std.unicode.utf8Encode(c, &char_buf) catch 0];
                    }
                    // Windows types a space for Ctrl+Space too
                    if (key == .space and mods.ctrl) _ = ui.commands.eat.text(events, ' ');
                }
                if (ev.kind == .press) if (legacyControl(key, mods, screen.modes)) |c| {
                    try out.append(gpa, c);
                    continue;
                };
                var buf: [128]u8 = undefined;
                try out.appendSlice(gpa, screen.encodeKey(&buf, kev));
            },
            else => {},
        }
    }
}

/// The key event `n`, `native` to Windows, as a key record: every key's
/// but those left to the interface, a modifier's own too, which the
/// interface sees as well, and releases. What the key typed is in its
/// record, so its text event goes with it.
fn record(gpa: Allocator, events: *core.EventList, n: *core.EventNode, native: core.wm.NativeKey, screen: *vt.Screen, selected: bool, out: *std.ArrayList(u8), seen: *Seen) Allocator.Error!void {
    const ev = n.v;
    // an input method's key, whose text comes by itself
    if (native.code == 0 or native.code == vk_processkey) return;
    // a key the interface has no name for, on some keyboards
    const key = ev.key orelse .ex0;
    const typed = native.char orelse 0;
    switch (key) {
        .ctrl, .shift, .alt => {},
        else => {
            const altgr = modifier.ctrl | modifier.alt;
            const types = typed >= ' ' and ev.modifiers & altgr == altgr;
            if (!types and !forShell(key, ev.modifiers, selected)) return;
            events.eat(n);
            if (ev.kind == .press) seen.typed = true;
        },
    }
    if (ev.kind == .press and key == .@"return") seen.enter = true;
    var text: []const u8 = "";
    // control characters come as no text, but for Return's
    if (ev.kind == .press and (typed >= ' ' or typed == '\r')) if (nextText(events, n)) |t| {
        // a second half's text would send the first again
        if (!std.mem.eql(u8, t.v.string, "\n") and !std.unicode.utf16IsLowSurrogate(typed)) text = t.v.string;
        events.eat(t);
    };
    const plain = (ui.commands.Binding{ .key = key, .modifiers = 0 }).codepoint();
    var buf: [128]u8 = undefined;
    try out.appendSlice(gpa, screen.encodeKey(&buf, .{
        .action = if (ev.kind == .release) .release else if (ev.is_repeat) .repeat else .press,
        .key = switch (key) {
            .ctrl => if (native.extended) .control_right else .control_left,
            .alt => if (native.extended) .alt_right else .alt_left,
            .shift => if (native.scan == right_shift_scan) .shift_right else .shift_left,
            else => vtKey(key),
        },
        .mods = .{
            .shift = ev.modifiers & modifier.shift != 0,
            .alt = ev.modifiers & modifier.alt != 0,
            .ctrl = ev.modifiers & modifier.ctrl != 0,
            .alt_right = native.right_alt,
            .ctrl_right = native.right_ctrl,
            .caps_lock = native.caps_lock,
            .num_lock = native.num_lock,
        },
        .text = text,
        .unshifted = if (plain == '\n') 0 else plain,
        .win32 = .{ .code = native.code, .scan = native.scan, .extended = native.extended, .char = native.char },
    }));
}

/// Windows' code of a key an input method took.
const vk_processkey = 0xe5;
const right_shift_scan = 0x36;

/// Ctrl+[, Ctrl+I and Ctrl+M as ESC, Tab and Return, as a console takes
/// them, while the program asked for no fuller encoding of keys; the
/// encoder sends them as `CSI u` (as fixterms says), which the Windows
/// pseudo console does not read as those keys.
fn legacyControl(key: Key, mods: vt.keys.Mods, modes: vt.Screen.Modes) ?u8 {
    if (!mods.ctrl or mods.shift or mods.alt or modes.kitty_keys != 0 or modes.modify_other_keys) return null;
    return switch (key) {
        .left_bracket => 0x1b,
        .i => '\t',
        .m => '\r',
        else => null,
    };
}

/// Whether a press of `key` with `mods` types text, which comes as a text
/// event: a key of a character, without Ctrl or Alt.
fn typesText(key: Key, mods: vt.keys.Mods) bool {
    if (mods.ctrl or mods.alt) return false;
    const c = (ui.commands.Binding{ .key = key, .modifiers = 0 }).codepoint();
    return c != 0 and c != '\n';
}

/// The text event after `n`, before another press.
fn nextText(events: *core.EventList, n: *core.EventNode) ?*core.EventNode {
    var it = events.next(n);
    while (it) |m| : (it = events.next(m)) {
        switch (m.v.kind) {
            .text => return m,
            .press => return null,
            else => {},
        }
    }
    return null;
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
    if (alt and ctrl) return !typesText(key, .{});
    if (ctrl and !shift and key == .v) return false;
    if (ctrl and !shift and key == .c and selected) return false;
    if (shift and !ctrl and key == .insert) return false;
    return true;
}

/// The terminal's name for `key`, by its place on the keyboard.
fn vtKey(key: Key) vt.keys.Key {
    return switch (key) {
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
        .f13 => .f13,
        .f14 => .f14,
        .f15 => .f15,
        .f16 => .f16,
        .f17 => .f17,
        .f18 => .f18,
        .f19 => .f19,
        .f20 => .f20,
        .f21 => .f21,
        .f22 => .f22,
        .f23 => .f23,
        .f24 => .f24,
        .tick => .backquote,
        .@"0" => .digit_0,
        .@"1" => .digit_1,
        .@"2" => .digit_2,
        .@"3" => .digit_3,
        .@"4" => .digit_4,
        .@"5" => .digit_5,
        .@"6" => .digit_6,
        .@"7" => .digit_7,
        .@"8" => .digit_8,
        .@"9" => .digit_9,
        .minus => .minus,
        .equal => .equal,
        .backspace => .backspace,
        .tab => .tab,
        .q => .q,
        .w => .w,
        .e => .e,
        .r => .r,
        .t => .t,
        .y => .y,
        .u => .u,
        .i => .i,
        .o => .o,
        .p => .p,
        .left_bracket => .bracket_left,
        .right_bracket => .bracket_right,
        .back_slash => .backslash,
        .caps_lock => .caps_lock,
        .a => .a,
        .s => .s,
        .d => .d,
        .f => .f,
        .g => .g,
        .h => .h,
        .j => .j,
        .k => .k,
        .l => .l,
        .semicolon => .semicolon,
        .quote => .quote,
        .@"return" => .enter,
        .z => .z,
        .x => .x,
        .c => .c,
        .v => .v,
        .b => .b,
        .n => .n,
        .m => .m,
        .comma => .comma,
        .period => .period,
        .slash => .slash,
        .space => .space,
        .scroll_lock => .scroll_lock,
        .pause => .pause,
        .insert => .insert,
        .home => .home,
        .page_up => .page_up,
        .delete => .delete,
        .end => .end,
        .page_down => .page_down,
        .up => .arrow_up,
        .left => .arrow_left,
        .down => .arrow_down,
        .right => .arrow_right,
        .num_lock => .num_lock,
        .num_slash => .numpad_divide,
        .num_star => .numpad_multiply,
        .num_minus => .numpad_subtract,
        .num_plus => .numpad_add,
        .num_period => .numpad_decimal,
        else => .unidentified,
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
