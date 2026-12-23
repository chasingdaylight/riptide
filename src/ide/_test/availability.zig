//! Tests: the menus and the palette show the Edit and Format commands
//! that have nothing to act on as unavailable, and do not run them; Tab
//! Order is checked while its mode is on.

const std = @import("std");
const core = @import("../../ui/core/__root__.zig");
const design_commands_test = @import("design_commands.zig");
const harness = @import("../../ui/core/_test/harness.zig");
const Availability = @import("../../ui/commands/Availability.zig");
const icons = @import("../../ui/icons/__root__.zig");

const testing = std.testing;
const flag = core.box_flag;
const Opened = design_commands_test.Opened;

/// Whether the item of command `name` in the open menu is unavailable.
fn disabled(o: *Opened, name: []const u8) !bool {
    var buf: [64]u8 = undefined;
    const root = o.f.h.state.rootBox() orelse return error.TestUnexpectedResult;
    const b = harness.findKey(root, try std.mem.print(&buf, "###cmd_{s}", .{name})) orelse return error.TestUnexpectedResult;
    return b.has(flag.disabled);
}

/// Whether some box under the item of `name` shows the check icon.
fn checked(o: *Opened, name: []const u8) !bool {
    var buf: [64]u8 = undefined;
    const root = o.f.h.state.rootBox() orelse return error.TestUnexpectedResult;
    const item = harness.findKey(root, try std.mem.print(&buf, "###cmd_{s}", .{name})) orelse return error.TestUnexpectedResult;
    var it: ?*core.Box = item;
    while (it) |b| : (it = b.recDfPre(item).next) {
        if (std.mem.eql(u8, core.displayPart(b.string), icons.text(Availability.check_icon))) return true;
    }
    return false;
}

fn openMenu(o: *Opened, name: []const u8) !void {
    try o.f.click(.left, name);
    for (0..6) |_| try o.f.step();
}

test "ide availability: the Format menu grays what the selection cannot do, and checks tab order" {
    var o: Opened = undefined;
    try o.init("g.form.zig");
    defer o.deinit();
    o.f.h.size = .{ .x = 800, .y = 600 };
    for (0..2) |_| try o.f.step();
    const session = &o.d.session;

    try openMenu(&o, "Format");
    try testing.expect(try disabled(&o, "align_lefts"));
    try testing.expect(try disabled(&o, "bring_to_front"));
    try testing.expect(!try disabled(&o, "tab_order"));
    try testing.expect(!try checked(&o, "tab_order"));

    // a click on an item that cannot run leaves the menu open
    try o.f.click(.left, "###cmd_align_lefts");
    try testing.expect(o.f.h.state.ctxMenuIsOpen(.fromString(.zero, "Format")));

    _ = try session.add(.button, 40, 20);
    _ = try session.add(.button, 80, 60);
    try session.selectAll();
    for (0..2) |_| try o.f.step();
    try testing.expect(!try disabled(&o, "align_lefts"));
    try testing.expect(try disabled(&o, "space_across"));

    try o.run("tab_order");
    for (0..2) |_| try o.f.step();
    try testing.expect(try checked(&o, "tab_order"));
    try testing.expect(try disabled(&o, "align_lefts"));
}

test "ide availability: the Edit menu's undo follows the form's history, and the palette does not run what cannot" {
    var o: Opened = undefined;
    try o.init("u.form.zig");
    defer o.deinit();
    o.f.h.size = .{ .x = 800, .y = 600 };
    for (0..2) |_| try o.f.step();
    o.f.frame.clipboard_has_text = false;

    try openMenu(&o, "Edit");
    try testing.expect(try disabled(&o, "undo"));
    try testing.expect(try disabled(&o, "paste"));
    try testing.expect(try disabled(&o, "select_all"));
    _ = try o.d.session.add(.button, 40, 20);
    for (0..2) |_| try o.f.step();
    try testing.expect(!try disabled(&o, "undo"));
    try testing.expect(try disabled(&o, "redo"));
    try testing.expect(!try disabled(&o, "duplicate"));
    try o.f.key(.esc, 0);

    // with nothing selected, Return on Duplicate does nothing and the palette stays open
    o.d.session.selectNone();
    try o.f.key(.f1, 0);
    try o.f.typeText("Duplicate");
    try o.f.key(.@"return", 0);
    try testing.expect(o.f.frame.lister.open);
    try testing.expectEqual(@as(usize, 1), o.d.session.controls.items.len);
}
