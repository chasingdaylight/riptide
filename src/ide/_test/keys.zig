//! Tests: keys run the commands bound to them in the window frame of
//! `riptide ui`, and the bindings are kept in the user file's text.

const std = @import("std");
const core = @import("../../ui/core/__root__.zig");
const commands = @import("../commands.zig");
const default_bindings = @import("../default_bindings.zig");
const frame_test = @import("frame.zig");
const Frame = @import("../Frame.zig");
const Spec = @import("../../ui/commands/Spec.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const m = core.wm.modifier;

fn key(f: *Fixture, k: core.wm.Key, modifiers: core.wm.Modifiers) !void {
    try f.h.push(.{ .kind = .press, .key = k, .modifiers = modifiers });
    try f.h.push(.{ .kind = .release, .key = k, .modifiers = modifiers });
    try f.step();
    try f.step();
}

test "ide keys: every default binding is of a command in the table" {
    for (default_bindings.entries) |e| {
        if (Spec.fromName(&commands.table, e.name) == null) {
            std.debug.print("no command {s}\n", .{e.name});
            return error.TestUnexpectedResult;
        }
    }
}

test "ide keys: Escape closes an open menu" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    for (0..3) |_| try f.step();
    try f.click(.left, "Panel");
    try testing.expect(f.h.state.ctxMenuIsOpen(.fromString(.zero, "Panel")));
    try key(&f, .esc, 0);
    try testing.expect(!f.h.state.anyCtxMenuIsOpen());
}

test "ide keys: arrows move through a menu and Return runs the item" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    for (0..3) |_| try f.step();
    const before = f.frame.tree.focused;
    try f.click(.left, "Panel");
    for (0..6) |_| try f.step();
    // the first press focuses Split Panel Up, two more Split Panel Right
    for (0..3) |_| try key(&f, .down, 0);
    try key(&f, .@"return", 0);
    try testing.expect(!f.h.state.anyCtxMenuIsOpen());
    try testing.expectEqual(before.next, f.frame.tree.focused);
}

test "ide keys: panel and tab bindings" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    for (0..3) |_| try f.step();
    const code = f.frame.tree.focused;
    try testing.expectEqual(@as(usize, 2), code.tabs.items.len);
    try key(&f, .page_down, m.ctrl);
    try testing.expect(code.selected_tab == code.tabs.items[1]);
    try key(&f, .w, m.ctrl);
    try testing.expectEqual(@as(usize, 1), code.tabs.items.len);
    try key(&f, .p, m.ctrl);
    try testing.expectEqual(code.next, f.frame.tree.focused);
    try key(&f, .equal, m.alt);
    try testing.expectEqual(@as(f32, 12), f.frame.font_size);
}

test "ide keys: Escape cancels a tab drag" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    for (0..6) |_| try f.step();
    const code = f.frame.tree.focused;
    const tab = code.tabs.items[0];
    var buf: [32]u8 = undefined;
    const p = try f.center(try std.fmt.bufPrint(&buf, "tab_{d}", .{tab.id}));
    try f.h.moveMouse(p.x, p.y);
    try f.step();
    try f.h.press(.left);
    try f.step();
    try f.h.moveMouse(p.x + 200, p.y + 150);
    for (0..3) |_| try f.step();
    try testing.expect(f.frame.panel_frame.drag.isTab(tab.id));
    try key(&f, .esc, 0);
    try testing.expect(!f.frame.panel_frame.drag.isActive());
    try f.h.release(.left);
    for (0..2) |_| try f.step();
    try testing.expectEqual(code, tab.panel);
}

test "ide keys: the bindings are written with the layout and read back" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.frame.key_map.add("close_tab", .{ .key = .f4, .modifiers = m.ctrl });
    const text = try f.frame.userText(testing.allocator);
    defer testing.allocator.free(text);
    var again: Frame = undefined;
    try again.init(testing.allocator, f.frame.fonts, text);
    defer again.deinit();
    try testing.expectEqualStrings("close_tab", again.key_map.commandOf(.{ .key = .f4, .modifiers = m.ctrl }) orelse return error.TestUnexpectedResult);
    try testing.expectEqual(f.frame.key_map.entries.items.len, again.key_map.entries.items.len);
    // a user file without bindings starts from the defaults
    var plain: Frame = undefined;
    try plain.init(testing.allocator, f.frame.fonts, "window: panels: { 1: watch }\n");
    defer plain.deinit();
    try testing.expectEqual(default_bindings.entries.len, plain.key_map.entries.items.len);
}

test "ide keys: reset_to_default_bindings drops the user's" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.frame.key_map.add("close_tab", .{ .key = .f4, .modifiers = m.ctrl });
    try f.frame.queue.push("reset_to_default_bindings", .{});
    try f.step();
    try testing.expectEqual(@as(?[]const u8, null), f.frame.key_map.commandOf(.{ .key = .f4, .modifiers = m.ctrl }));
}
