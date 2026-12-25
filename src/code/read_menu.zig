//! Reading a form's menu: Zig's `.menu = &.{ .{ ... }, ... }`, C's
//! `.menu = (const RiptideMenuItem[]){ { ... }, ... }` with `.menu_count`;
//! an item's submenu is its `.items`, written the same way (C's with `.count`),
//! and its shortcut `.shortcut = .{ .key = .o, .ctrl = true }` (C's without the `.`).

const std = @import("std");

const Layout = @import("Layout.zig");
const keys = @import("../form/keys.zig");
const literal = @import("literal.zig");
const menu = @import("../form/menu.zig");
const read = @import("read.zig");
const read_zig = @import("read_zig.zig");
const syntax = @import("syntax.zig");

const ts = syntax.ts;
const Node = ts.TSNode;
const Reader = read.Reader;

/// C's type of a menu's items
pub const item_type = "RiptideMenuItem";

/// A menu as read: its items, each with its ID, its index, and where they are written
pub const Read = struct {
    items: []const menu.Item,
    list: Layout.List,
    layout: []const Layout.MenuItem,
};

/// The menu `value` says, depth first; `count` is C's `.menu_count`
pub fn readMenu(reader: *Reader, value: Node, count: ?Node, at: Node) read.Error!Read {
    var out: Out = .{};
    const top = try level(reader, &out, value, count, at, 0);
    if (menu.problem(out.items.items)) |p| {
        var buf: [128]u8 = undefined;
        var w: std.Io.Writer = .fixed(&buf);
        p.fault.say(&w, p.index) catch {};
        return reader.fail(value, "{s}", .{w.buffered()});
    }
    return .{ .items = out.items.items, .list = top, .layout = out.layout.items };
}

const Out = struct {
    items: std.ArrayList(menu.Item) = .empty,
    layout: std.ArrayList(Layout.MenuItem) = .empty,
};

fn level(reader: *Reader, out: *Out, value: Node, count: ?Node, at: Node, depth: u8) read.Error!Layout.List {
    if (depth > menu.max_depth) return reader.fail(value, "the menu is more than {d} levels deep", .{menu.max_depth + 1});
    const braces = try listOf(reader, value);
    const node_type = switch (reader.language) {
        .zig => "anonymous_struct_initializer",
        .c => "initializer_list",
    };
    var nodes: []const Node = undefined;
    const list = try reader.list(braces, node_type, "a menu", &nodes);
    try countOf(reader, count, nodes.len, at, depth);
    for (nodes) |node| {
        var values: []const Node = undefined;
        const init = try reader.init(try reader.structOf(node, "a menu item"), "a menu item", &values);
        const index = out.items.items.len;
        var item: menu.Item = .{ .id = @intCast(index), .depth = depth };
        var where: Layout.MenuItem = .{ .init = init };
        var sub: ?Node = null;
        var sub_count: ?Node = null;
        for (init.entries, values) |entry, v| switch (entry.field) {
            .text => item.text = try reader.string(v),
            .letter => item.letter = literal.readLetter(reader.text(v)) catch return reader.fail(v, "a letter is a letter or digit in quotes, 'F', not {s}", .{reader.text(v)}),
            .shortcut => item.shortcut = try shortcutOf(reader, v, &where.shortcut),
            .separator => item.separator = try reader.boolean(v),
            .click => item.click = try reader.handler(v),
            .items => sub = v,
            .count => sub_count = v,
            else => return reader.fail(v, "a menu item has no field \"{t}\"", .{entry.field}),
        };
        try out.items.append(reader.arena, item);
        try out.layout.append(reader.arena, where);
        if (sub) |s| {
            // the list grows as the submenu is read
            const items = try level(reader, out, s, sub_count, node, depth + 1);
            out.layout.items[index].items = items;
            if (out.items.items.len == index + 1) return reader.fail(s, "a submenu has no items; leave .items out for none", .{});
        } else if (sub_count) |c| return reader.fail(c, "a menu item without .items has no .count", .{});
    }
    return list;
}

/// A shortcut: its key, and whether Ctrl, Shift and Alt are held; `where` is its struct literal
fn shortcutOf(reader: *Reader, node: Node, where: *?Layout.Init) read.Error!keys.Shortcut {
    var values: []const Node = undefined;
    const init = try reader.init(try reader.structOf(node, "a shortcut"), "a shortcut", &values);
    where.* = init;
    var out: keys.Shortcut = .{};
    for (init.entries, values) |entry, v| switch (entry.field) {
        .key => out.key = literal.readKey(reader.language, reader.text(v)) catch return reader.fail(v, "no key is named {s}", .{reader.text(v)}),
        .ctrl => out.ctrl = try reader.boolean(v),
        .shift => out.shift = try reader.boolean(v),
        .alt => out.alt = try reader.boolean(v),
        else => return reader.fail(v, "a shortcut has no field \"{t}\"", .{entry.field}),
    };
    return out;
}

/// The braces of a menu's list: Zig's `&.{ ... }`, C's `(const RiptideMenuItem[]){ ... }`
fn listOf(reader: *Reader, value: Node) read.Error!Node {
    switch (reader.language) {
        .zig => return read_zig.rowsLiteral(value) orelse reader.fail(value, "a menu is &.{{ items }}, not {s}", .{reader.text(value)}),
        .c => {
            const usage = "a menu is (const " ++ item_type ++ "[]){{ items }}";
            if (!syntax.is(value, "compound_literal_expression")) return reader.fail(value, usage ++ ", not {s}", .{reader.text(value)});
            const t = syntax.field(value, "type") orelse return reader.fail(value, usage, .{});
            var words = std.mem.tokenizeAny(u8, reader.text(t), " \t\r\n");
            for ([_][]const u8{ "const", item_type ++ "[]" }) |want| {
                const got = words.next() orelse return reader.fail(t, usage, .{});
                if (!std.mem.eql(u8, got, want)) return reader.fail(t, usage ++ ", not ({s})", .{reader.text(t)});
            }
            if (words.next() != null) return reader.fail(t, usage ++ ", not ({s})", .{reader.text(t)});
            return syntax.field(value, "value") orelse reader.fail(value, usage, .{});
        },
    }
}

/// C: a menu's count is the number of its items; Zig has none
fn countOf(reader: *Reader, count: ?Node, len: usize, at: Node, depth: u8) read.Error!void {
    const field = if (depth == 0) "menu_count" else "count";
    if (reader.language == .zig) {
        if (count) |node| return reader.fail(node, "Zig's menu has no field \"{s}\"", .{field});
        return;
    }
    const node = count orelse return reader.fail(at, "the menu has its count, .{s} = {d}", .{ field, len });
    if (try reader.number(u32, node) != len) return reader.fail(node, "the menu's count of its items is {d}: .{s} = {d}", .{ len, field, len });
}
