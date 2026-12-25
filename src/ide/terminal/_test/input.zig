//! Tests: the window's keys as a terminal's input, and pasted text.

const std = @import("std");
const vt = @import("rstd").vt;
const core = @import("../../../ui/core/__root__.zig");
const input = @import("../input.zig");

const testing = std.testing;
const m = core.wm.modifier;

/// The bytes of `events` for the shell of a screen given `modes`, and the events left.
fn takenIn(modes: []const u8, events: []const core.Event, selected: bool, want: []const u8, left: usize) !void {
    _ = try takenAs(.off, modes, events, selected, want, left);
}

fn takenAs(records: vt.Screen.Win32Keys, modes: []const u8, events: []const core.Event, selected: bool, want: []const u8, left: usize) !input.Seen {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var list: core.EventList = .empty;
    for (events) |e| _ = try list.push(a, e);
    var out: std.ArrayList(u8) = .empty;
    var seen: input.Seen = .{};
    var screen = try vt.Screen.init(testing.allocator, 8, 2, 0);
    defer screen.deinit();
    screen.win32_keys = records;
    screen.feed(modes);
    try input.take(a, &list, &screen, selected, &out, &seen);
    try testing.expectEqualStrings(want, out.items);
    try testing.expectEqual(left, list.count);
    return seen;
}

fn taken(events: []const core.Event, selected: bool, want: []const u8, left: usize) !void {
    return takenIn("", events, selected, want, left);
}

test "ide terminal input: text, special keys and Ctrl with a letter go to the shell" {
    try taken(&.{
        .{ .kind = .press, .key = .l },
        .{ .kind = .text, .string = "l" },
        .{ .kind = .text, .string = "s" },
        .{ .kind = .press, .key = .@"return" },
        .{ .kind = .text, .string = "\n" },
        .{ .kind = .press, .key = .up },
        .{ .kind = .press, .key = .c, .modifiers = m.ctrl },
        .{ .kind = .press, .key = .left, .modifiers = m.ctrl },
        .{ .kind = .press, .key = .x, .modifiers = m.ctrl | m.alt },
    }, false, "ls\r\x1b[A\x03\x1b[1;5D", 1);
}

test "ide terminal input: Ctrl+Shift, Alt alone and paste keys are left to the interface" {
    try taken(&.{
        .{ .kind = .press, .key = .p, .modifiers = m.ctrl | m.shift },
        .{ .kind = .press, .key = .f, .modifiers = m.alt },
        .{ .kind = .press, .key = .v, .modifiers = m.ctrl },
        .{ .kind = .press, .key = .insert, .modifiers = m.shift },
        .{ .kind = .press, .key = .alt },
        .{ .kind = .release, .key = .p, .modifiers = m.ctrl | m.shift },
    }, false, "", 6);
}

test "ide terminal input: releases go to the shell, which sends them only if the program asks" {
    const keys = [_]core.Event{
        .{ .kind = .press, .key = .a },
        .{ .kind = .text, .string = "a" },
        .{ .kind = .release, .key = .a },
    };
    try taken(&keys, false, "a", 0);
    // the Kitty keyboard protocol, its events' kinds asked for (flags 1 and 2)
    try takenIn("\x1b[>3u", &keys, false, "a\x1b[97;1:3u", 0);
}

test "ide terminal input: Ctrl with a key, as the encoder makes it" {
    try taken(&.{
        .{ .kind = .press, .key = .left_bracket, .modifiers = m.ctrl },
        .{ .kind = .press, .key = .@"2", .modifiers = m.ctrl },
        .{ .kind = .press, .key = .a, .modifiers = m.ctrl },
        .{ .kind = .press, .key = .i, .modifiers = m.ctrl },
    }, false, "\x1b\x00\x01\t", 0);
    // modifyOtherKeys, as the program asks
    try takenIn("\x1b[>4;2m", &.{.{ .kind = .press, .key = .a, .modifiers = m.ctrl }}, false, "\x1b[27;5;97~", 0);
    // and Ctrl+[ as the Kitty protocol says, once the program asks
    try takenIn("\x1b[>1u", &.{.{ .kind = .press, .key = .left_bracket, .modifiers = m.ctrl }}, false, "\x1b[91;5u", 0);
}

test "ide terminal input: Ctrl+C copies while text is selected" {
    try taken(&.{
        .{ .kind = .press, .key = .c, .modifiers = m.ctrl },
        .{ .kind = .press, .key = .c, .modifiers = m.ctrl | m.shift },
        .{ .kind = .text, .string = "a" },
    }, true, "a", 2);
}

test "ide terminal input: pasted lines end with Return, inside marks if asked for" {
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(testing.allocator);
    try input.paste(testing.allocator, "a\r\nb\nc\x1b", .{}, &out);
    try testing.expectEqualStrings("a\rb\rc", out.items);
    out.clearRetainingCapacity();
    try input.paste(testing.allocator, "x", .{ .bracketed_paste = true }, &out);
    try testing.expectEqualStrings("\x1b[200~x\x1b[201~", out.items);
}

/// The console host's question for Windows' key records.
const ask = "\x1b[?9001h";

test "ide terminal input: Windows' key records with the codes the messages gave" {
    // a German keyboard's # with Ctrl, which a US one has as another key
    const hash: core.wm.NativeKey = .{ .code = 0xbf, .scan = 0x2b, .extended = false, .char = 0x1c };
    const ctrl: core.wm.NativeKey = .{ .code = 0x11, .scan = 0x1d, .extended = false, .char = 0 };
    const keys = [_]core.Event{
        .{ .kind = .press, .key = .ctrl, .native = ctrl },
        .{ .kind = .press, .key = .slash, .modifiers = m.ctrl, .native = hash },
        .{ .kind = .release, .key = .slash, .modifiers = m.ctrl, .native = hash },
        .{ .kind = .release, .key = .ctrl, .native = ctrl },
    };
    const records = "\x1b[17;29;0;1;8;1_\x1b[191;43;28;1;8;1_\x1b[191;43;28;0;8;1_\x1b[17;29;0;0;0;1_";
    // the interface sees the modifier's own key too
    const seen = try takenAs(.asked, ask, &keys, false, records, 2);
    try testing.expect(seen.typed and !seen.enter);
    // a console server takes them in any mode
    _ = try takenAs(.always, "", &keys, false, records, 2);
    // a modifier alone, or a release, types nothing
    const alone = try takenAs(.asked, ask, keys[2..], false, "\x1b[191;43;28;0;8;1_\x1b[17;29;0;0;0;1_", 1);
    try testing.expect(!alone.typed);
}

test "ide terminal input: a key record takes the text with it" {
    const a: core.wm.NativeKey = .{ .code = 'A', .scan = 0x1e, .extended = false, .char = 'a' };
    const enter: core.wm.NativeKey = .{ .code = 0x0d, .scan = 0x1c, .extended = false, .char = '\r' };
    const seen = try takenAs(.asked, ask, &.{
        .{ .kind = .press, .key = .a, .native = a },
        .{ .kind = .text, .string = "a" },
        .{ .kind = .press, .key = .@"return", .native = enter },
        .{ .kind = .text, .string = "\n" },
        // an input method's text, whose key was not the shell's
        .{ .kind = .press, .native = .{ .code = 0xe5, .scan = 0x1e, .extended = false, .char = 0 } },
        .{ .kind = .text, .string = "\u{3042}" },
    }, false, "\x1b[65;30;97;1;0;1_\x1b[13;28;13;1;0;1_\u{3042}", 1);
    try testing.expect(seen.enter);
    // AltGr+Q on a German keyboard, and a dead key
    _ = try takenAs(.asked, ask, &.{
        .{ .kind = .press, .key = .q, .modifiers = m.ctrl | m.alt, .native = .{ .code = 'Q', .scan = 0x10, .extended = false, .char = '@', .right_alt = true } },
        .{ .kind = .text, .modifiers = m.ctrl | m.alt, .string = "@" },
        .{ .kind = .press, .key = .right_bracket, .native = .{ .code = 0xdd, .scan = 0x0d, .extended = false, .char = 0 } },
    }, false, "\x1b[81;16;64;1;9;1_\x1b[221;13;0;1;0;1_", 0);
    // the emoji panel's two halves, whose text comes with the second
    _ = try takenAs(.asked, ask, &.{
        .{ .kind = .press, .key = .ex8, .native = .{ .code = 0xe7, .scan = 0, .extended = false, .char = 0xd83d } },
        .{ .kind = .press, .key = .ex8, .native = .{ .code = 0xe7, .scan = 0, .extended = false, .char = 0xde00 } },
        .{ .kind = .text, .string = "\u{1f600}" },
    }, false, "\x1b[231;0;55357;1;0;1_\x1b[231;0;56832;1;0;1_", 0);
}

test "ide terminal input: key records leave the interface its keys" {
    const n: core.wm.NativeKey = .{ .code = 'P', .scan = 0x19, .extended = false, .char = 0 };
    _ = try takenAs(.asked, ask, &.{
        .{ .kind = .press, .key = .p, .modifiers = m.ctrl | m.shift, .native = n },
        .{ .kind = .press, .key = .f, .modifiers = m.alt, .native = n },
        .{ .kind = .press, .key = .v, .modifiers = m.ctrl, .native = n },
        .{ .kind = .press, .key = .insert, .modifiers = m.shift, .native = n },
        .{ .kind = .press, .key = .c, .modifiers = m.ctrl, .native = n },
        .{ .kind = .press, .key = .x, .modifiers = m.ctrl | m.alt, .native = n },
    }, true, "", 6);
    // a program that asked for the Kitty protocol gets that
    _ = try takenAs(.asked, ask ++ "\x1b[>1u", &.{.{ .kind = .press, .key = .left_bracket, .modifiers = m.ctrl, .native = n }}, false, "\x1b[91;5u", 0);
}
