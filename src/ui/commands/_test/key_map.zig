//! Tests: the key map, its lookups and its config text.

const std = @import("std");
const commands = @import("../__root__.zig");
const wm = @import("../../core/wm.zig");

const testing = std.testing;
const KeyMap = commands.KeyMap;
const m = wm.modifier;

const defaults = [_]KeyMap.Entry{
    .{ .name = "open_palette", .binding = .{ .key = .f1 } },
    .{ .name = "open_palette", .binding = .{ .key = .p, .modifiers = m.ctrl | m.shift } },
    .{ .name = "close_panel", .binding = .{ .key = .p, .modifiers = m.ctrl | m.shift | m.alt } },
};

test "key map: a binding's command, a command's bindings" {
    var map: KeyMap = try .fromEntries(testing.allocator, &defaults);
    defer map.deinit();
    try testing.expectEqualStrings("open_palette", map.commandOf(.{ .key = .p, .modifiers = m.ctrl | m.shift }) orelse return error.TestUnexpectedResult);
    try testing.expectEqual(@as(?[]const u8, null), map.commandOf(.{ .key = .p }));
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    try testing.expectEqualSlices(usize, &.{ 0, 1 }, try map.indicesOf(arena_state.allocator(), "open_palette"));
    map.removeAt(0);
    try testing.expectEqual(@as(?[]const u8, null), map.commandOf(.{ .key = .f1 }));
}

test "key map: written as config text and read back" {
    var map: KeyMap = try .fromEntries(testing.allocator, &defaults);
    defer map.deinit();
    const text = try map.write(testing.allocator);
    defer testing.allocator.free(text);
    try testing.expectEqualStrings(
        \\keybindings:
        \\{
        \\  { open_palette f1 }
        \\  { open_palette p ctrl shift }
        \\  { close_panel p ctrl shift alt }
        \\}
        \\
    , text);
    var back = try KeyMap.read(testing.allocator, text) orelse return error.TestUnexpectedResult;
    defer back.deinit();
    try testing.expectEqual(map.entries.items.len, back.entries.items.len);
    for (map.entries.items, back.entries.items) |a, b| {
        try testing.expectEqualStrings(a.name, b.name);
        try testing.expect(a.binding.eql(b.binding));
    }
}

test "key map: text without key bindings has none; every list is read" {
    try testing.expectEqual(@as(?KeyMap, null), try KeyMap.read(testing.allocator, "window: panels: { a }\n"));
    const text =
        \\window: panels: { a }
        \\keybindings: { {cancel esc} {PAGE_UP next_tab ctrl} {no_key ctrl} }
        \\keybindings: { {accept return} }
        \\
    ;
    var map = try KeyMap.read(testing.allocator, text) orelse return error.TestUnexpectedResult;
    defer map.deinit();
    try testing.expectEqual(@as(usize, 3), map.entries.items.len);
    try testing.expectEqualStrings("next_tab", map.commandOf(.{ .key = .page_up, .modifiers = m.ctrl }) orelse return error.TestUnexpectedResult);
    try testing.expectEqualStrings("accept", map.commandOf(.{ .key = .@"return" }) orelse return error.TestUnexpectedResult);
}
