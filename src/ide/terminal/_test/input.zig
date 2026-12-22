//! Tests: the window's keys as a terminal's input, and pasted text.

const std = @import("std");
const core = @import("../../../ui/core/__root__.zig");
const input = @import("../input.zig");

const testing = std.testing;
const m = core.wm.modifier;

/// The bytes of `events` for the shell, and the events left.
fn taken(events: []const core.Event, selected: bool, want: []const u8, left: usize) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var list: core.EventList = .empty;
    for (events) |e| _ = try list.push(a, e);
    var out: std.ArrayList(u8) = .empty;
    var enter = false;
    try input.take(a, &list, .{}, selected, &out, &enter);
    try testing.expectEqualStrings(want, out.items);
    try testing.expectEqual(left, list.count);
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

test "ide terminal input: Ctrl+Shift, Alt alone, paste keys and releases are left to the interface" {
    try taken(&.{
        .{ .kind = .press, .key = .p, .modifiers = m.ctrl | m.shift },
        .{ .kind = .press, .key = .f, .modifiers = m.alt },
        .{ .kind = .press, .key = .v, .modifiers = m.ctrl },
        .{ .kind = .press, .key = .insert, .modifiers = m.shift },
        .{ .kind = .press, .key = .alt },
        .{ .kind = .release, .key = .a },
    }, false, "", 6);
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
