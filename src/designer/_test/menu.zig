//! Tests: the menu editor's changes to a form's menu

const std = @import("std");

const Form = @import("../../form/Form.zig");
const Session = @import("../Session.zig");
const menu_editing = @import("../menu_editing.zig");
const menu_properties = @import("../menu_properties.zig");
const Tied = @import("tied.zig").Tied;

const testing = std.testing;
const Item = Form.menus.Item;

/// The menu's items as "depth text" lines, a separator as "-"
fn outline(items: []const Item) ![]const u8 {
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    for (items) |item| try out.writer.print("{d}{s} ", .{ item.depth, if (item.separator) "-" else item.text });
    return testing.allocator.dupe(u8, out.written());
}

fn expectOutline(want: []const u8, items: []const Item) !void {
    const got = try outline(items);
    defer testing.allocator.free(got);
    try testing.expectEqualStrings(want, got);
}

const sample = [_]Item{
    .{ .text = "File" },
    .{ .depth = 1, .text = "Open" },
    .{ .depth = 1, .text = "Recent" },
    .{ .depth = 2, .text = "One" },
    .{ .depth = 1, .text = "Close" },
    .{ .text = "Help" },
};

test "menu: items added after the selected one and its submenu, or in it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var e = try menu_editing.add(a, &sample, 2, .item, 9);
    try expectOutline("0File 1Open 1Recent 2One 1Item 1Close 0Help ", e.items);
    try testing.expectEqual(4, e.index);
    e = try menu_editing.add(a, &sample, 2, .sub_item, 9);
    try expectOutline("0File 1Open 1Recent 2One 2Item 1Close 0Help ", e.items);
    e = try menu_editing.add(a, &sample, null, .separator, 9);
    try expectOutline("0File 1Open 1Recent 2One 1Close 0Help 0- ", e.items);
    // an item with a handler opens no submenu
    var clicked = sample;
    clicked[1].click = "open";
    try testing.expectError(error.NoRoom, menu_editing.add(a, &clicked, 1, .sub_item, 9));
    try testing.expectError(error.NothingThere, menu_editing.add(a, &sample, null, .sub_item, 9));
}

test "menu: removed with its submenu, and moved past a whole submenu" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var e = try menu_editing.remove(a, &sample, 2);
    try expectOutline("0File 1Open 1Close 0Help ", e.items);
    try testing.expectEqual(2, e.index);
    e = try menu_editing.move(a, &sample, 4, true);
    try expectOutline("0File 1Open 1Close 1Recent 2One 0Help ", e.items);
    try testing.expectEqual(2, e.index);
    e = try menu_editing.move(a, &sample, 1, false);
    try expectOutline("0File 1Recent 2One 1Open 1Close 0Help ", e.items);
    try testing.expectEqual(3, e.index);
    e = try menu_editing.move(a, &sample, 5, true);
    try expectOutline("0Help 0File 1Open 1Recent 2One 1Close ", e.items);
    // not past the edge of its own submenu
    try testing.expectError(error.NoRoom, menu_editing.move(a, &sample, 1, true));
    try testing.expectError(error.NoRoom, menu_editing.move(a, &sample, 4, false));
    try testing.expectError(error.NoRoom, menu_editing.move(a, &sample, 3, true));
}

test "menu: in and out" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var e = try menu_editing.indent(a, &sample, 4);
    try expectOutline("0File 1Open 1Recent 2One 2Close 0Help ", e.items);
    e = try menu_editing.indent(a, &sample, 2);
    try expectOutline("0File 1Open 2Recent 3One 1Close 0Help ", e.items);
    try testing.expectError(error.NoRoom, menu_editing.indent(a, &sample, 1));
    // out: after its parent's submenu, its later siblings staying in it
    e = try menu_editing.outdent(a, &sample, 2);
    try expectOutline("0File 1Open 1Close 0Recent 1One 0Help ", e.items);
    try testing.expectEqual(3, e.index);
    try testing.expectError(error.NoRoom, menu_editing.outdent(a, &sample, 0));
    // every result is a menu without a problem
    try testing.expectEqual(null, Form.menus.problem(e.items));
}

test "menu: the properties set an item's fields and the buttons change it, each undone as one" {
    var tied: Tied = undefined;
    try tied.init(testing.allocator, .zig, &.{});
    defer tied.deinit();
    const session = &tied.session;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var done = try menu_properties.apply(session, null, .item);
    try testing.expectEqual(0, done.index);
    try testing.expectEqual(null, try menu_properties.set(a, session, 0, .text, "File"));
    try testing.expectEqual(null, try menu_properties.set(a, session, 0, .letter, "f"));
    try testing.expectEqual('f', session.form.menu[0].letter);
    try testing.expect(try menu_properties.set(a, session, 0, .letter, "x") != null);
    done = try menu_properties.apply(session, 0, .sub_item);
    try testing.expectEqual(1, done.index);
    try testing.expectEqual(null, try menu_properties.set(a, session, 1, .click, "quit"));
    try testing.expect(try menu_properties.set(a, session, 1, .click, "not a name") != null);
    // an item that opens a submenu shows no handler
    try testing.expect(!menu_properties.shown(session, 0, .click));
    try testing.expect(menu_properties.shown(session, 1, .click));
    // a text without the letter drops it
    try testing.expectEqual(null, try menu_properties.set(a, session, 0, .text, "Main"));
    try testing.expectEqual(0, session.form.menu[0].letter);
    try expectOutline("0Main 1Item ", session.form.menu);
    done = try menu_properties.apply(session, 1, .up);
    try testing.expect(done.why != null);
    try testing.expect(try session.undo());
    try testing.expectEqualStrings("File", session.form.menu[0].text);
    try testing.expect(try session.undo());
    try testing.expectEqualStrings("", session.form.menu[1].click);
    try testing.expectEqual(null, session.form.problem());
}

test "menu: the shortcut is set by its text, and no two items share one" {
    var tied: Tied = undefined;
    try tied.init(testing.allocator, .zig, &.{});
    defer tied.deinit();
    const session = &tied.session;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    _ = try menu_properties.apply(session, null, .item);
    _ = try menu_properties.apply(session, 0, .item);
    try testing.expectEqual(null, try menu_properties.set(a, session, 0, .shortcut, "ctrl+o"));
    try testing.expect(session.form.menu[0].shortcut.eql(.{ .key = .o, .ctrl = true }));
    try testing.expectEqualStrings("Ctrl+O", try menu_properties.value(a, session, 0, .shortcut));
    try testing.expectEqualStrings("Item    Ctrl+O", try menu_properties.rowText(a, &session.form.menu[0]));
    try testing.expect(try menu_properties.set(a, session, 1, .shortcut, "Ctrl+O") != null);
    try testing.expect(try menu_properties.set(a, session, 1, .shortcut, "Hyper+O") != null);
    // an item with a shortcut is a command, which opens no submenu
    const done = try menu_properties.apply(session, 0, .sub_item);
    try testing.expect(done.why != null);
    try testing.expectEqual(null, try menu_properties.set(a, session, 0, .shortcut, ""));
    try testing.expectEqual(.none, session.form.menu[0].shortcut.key);
    try testing.expect(try session.undo());
    try testing.expectEqual(.o, session.form.menu[0].shortcut.key);
}

test "menu: a new item's ID is no other item's or control's" {
    const form: Form = .{
        .controls = &.{.{ .id = 4, .kind = .button, .name = "ok", .width = 8, .height = 8 }},
        .menu = &.{ .{ .id = 0, .text = "File" }, .{ .id = 7, .depth = 1, .text = "Open" } },
    };
    var session: Session = try .init(testing.allocator, &form);
    defer session.deinit();
    _ = try menu_properties.apply(&session, 1, .item);
    _ = try menu_properties.apply(&session, null, .separator);
    const items = session.form.menu;
    try testing.expectEqual(4, items.len);
    try testing.expectEqual(8, items[2].id);
    try testing.expectEqual(9, items[3].id);
    // a change of an item's fields keeps its ID
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqual(null, try menu_properties.set(arena.allocator(), &session, 1, .text, "Open file"));
    try testing.expectEqual(7, session.form.menu[1].id);
}

test "menu: a C form's handler may not have a control's name" {
    var session: Session = try .init(testing.allocator, &.{ .controls = &.{.{ .kind = .button, .name = "HELLO_OK", .width = 8, .height = 8 }} });
    defer session.deinit();
    session.c_names = .{};
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    _ = try menu_properties.apply(&session, null, .item);
    try testing.expect(try menu_properties.set(arena.allocator(), &session, 0, .click, "HELLO_OK") != null);
}
