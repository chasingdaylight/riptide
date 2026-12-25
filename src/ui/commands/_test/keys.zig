//! Tests: the keys' names, a binding's string and the character it types.

const std = @import("std");
const commands = @import("../__root__.zig");
const wm = @import("../../core/wm.zig");

const testing = std.testing;
const Binding = commands.Binding;
const keys = commands.keys;
const m = wm.modifier;

test "keys: display and config names, read back in any case" {
    try testing.expectEqualStrings("Page Up", keys.displayName(.page_up));
    try testing.expectEqualStrings("page_up", keys.cfgName(.page_up));
    try testing.expectEqualStrings("numpad_0", keys.cfgName(.num0));
    try testing.expectEqualStrings("backslash", keys.cfgName(.back_slash));
    try testing.expectEqualStrings("Escape", keys.displayName(.esc));
    try testing.expectEqual(@as(?wm.Key, .num0), keys.fromCfgName("NUMPAD_0"));
    try testing.expectEqual(@as(?wm.Key, .left_mouse_button), keys.fromCfgName("left_mouse"));
    try testing.expectEqual(@as(?wm.Key, null), keys.fromCfgName("open_palette"));
}

test "keys: a binding's string names the modifiers, then the key" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    try testing.expectEqualStrings("Ctrl + Shift + P", try (Binding{ .key = .p, .modifiers = m.ctrl | m.shift }).string(a));
    try testing.expectEqualStrings("Ctrl + Shift + Alt + Page Down", try (Binding{ .key = .page_down, .modifiers = m.ctrl | m.shift | m.alt }).string(a));
    try testing.expectEqualStrings("F1", try (Binding{ .key = .f1 }).string(a));
}

test "keys: the character a binding types" {
    try testing.expectEqual(@as(u21, '\n'), (Binding{ .key = .@"return" }).codepoint());
    try testing.expectEqual(@as(u21, ' '), (Binding{ .key = .space }).codepoint());
    try testing.expectEqual(@as(u21, 'p'), (Binding{ .key = .p }).codepoint());
    try testing.expectEqual(@as(u21, 'P'), (Binding{ .key = .p, .modifiers = m.shift }).codepoint());
    try testing.expectEqual(@as(u21, 0), (Binding{ .key = .p, .modifiers = m.ctrl }).codepoint());
    try testing.expectEqual(@as(u21, '<'), (Binding{ .key = .comma, .modifiers = m.shift }).codepoint());
    try testing.expectEqual(@as(u21, 0), (Binding{ .key = .esc }).codepoint());
    // a digit whatever the modifiers, as the reference
    try testing.expectEqual(@as(u21, '2'), (Binding{ .key = .@"2", .modifiers = m.ctrl }).codepoint());
}
