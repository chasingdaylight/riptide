//! Tests: the menus of `riptide ui` show each command's bindings, which
//! can be changed there, and the Help menu opens the palette.

const std = @import("std");
const core = @import("../../ui/core/__root__.zig");
const frame_test = @import("frame.zig");
const harness = @import("../../ui/core/_test/harness.zig");
const Binding = @import("../../ui/commands/Binding.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const m = core.wm.modifier;

fn openMenu(f: *Fixture, name: []const u8) !void {
    try f.init();
    // wide enough for every menu's name
    f.h.size = .{ .x = 800, .y = 600 };
    for (0..3) |_| try f.step();
    try f.click(.left, name);
    for (0..6) |_| try f.step();
}

/// The box of menu item `name`.
fn item(f: *Fixture, name: []const u8) !*core.Box {
    var buf: [64]u8 = undefined;
    const root = f.h.state.rootBox() orelse return error.TestUnexpectedResult;
    return harness.findKey(root, try std.fmt.bufPrint(&buf, "###cmd_{s}", .{name})) orelse error.TestUnexpectedResult;
}

/// The first box under `root` whose string shows `text`.
fn findShown(root: *core.Box, text: []const u8) ?*core.Box {
    var it: ?*core.Box = root;
    while (it) |b| : (it = b.recDfPre(root).next) {
        if (std.mem.eql(u8, core.displayPart(b.string), text)) return b;
    }
    return null;
}

test "ide menus: an item shows its bindings at its right" {
    var f: Fixture = undefined;
    try openMenu(&f, "Panel");
    defer f.deinit();
    const split = try item(&f, "new_panel_right");
    const binding = findShown(split, "Ctrl + P") orelse return error.TestUnexpectedResult;
    const name = findShown(split, "Split Panel Right") orelse return error.TestUnexpectedResult;
    try testing.expect(binding.rect.min.x > name.rect.max.x);
    _ = harness.findKey(split, "###add_binding") orelse return error.TestUnexpectedResult;
}

test "ide menus: a binding changed from a menu, which stays open" {
    var f: Fixture = undefined;
    try openMenu(&f, "Window");
    defer f.deinit();
    const inc = try item(&f, "inc_window_font_size");
    const button = findShown(inc, "Alt + Equal") orelse return error.TestUnexpectedResult;
    const p = button.rect.center();
    try f.h.moveMouse(p.x, p.y);
    try f.step();
    try f.h.press(.left);
    try f.step();
    try f.h.release(.left);
    try f.step();
    try testing.expect(f.frame.rebind.isFor("inc_window_font_size", 0));
    try testing.expect(f.h.state.ctxMenuIsOpen(.fromString(.zero, "Window")));
    try f.key(.f5, 0);
    try testing.expect(!f.frame.rebind.active);
    try testing.expectEqual(Binding{ .key = .f5 }, f.frame.key_map.entries.items[0].binding);
    try testing.expectEqualStrings("inc_window_font_size", f.frame.key_map.entries.items[0].name);
}

test "ide menus: the Help menu's button opens the palette" {
    var f: Fixture = undefined;
    try openMenu(&f, "Help");
    defer f.deinit();
    const root = f.h.state.rootBox() orelse return error.TestUnexpectedResult;
    _ = findShown(root, "(F1)") orelse return error.TestUnexpectedResult;
    try f.click(.left, "###open_palette");
    try testing.expect(f.frame.lister.open);
    try testing.expect(!f.h.state.anyCtxMenuIsOpen());
}
