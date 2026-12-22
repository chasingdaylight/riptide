//! Reading a form's menu: Zig's `.menu = &.{ .{ ... }, ... }`, C's
//! `.menu = (const RiptideMenuItem[]){ { ... }, ... }` with `.menu_count`;
//! an item's submenu is its `.items`, written the same way (C's with `.count`),
//! and its shortcut `.shortcut = .{ .key = .o, .ctrl = true }` (C's without the `.`).

const std = @import("std");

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

/// The menu `value` says, depth first; `count` is C's `.menu_count`
pub fn readMenu(reader: *Reader, value: Node, count: ?Node, at: Node) read.Error![]const menu.Item {
    var items: std.ArrayList(menu.Item) = .empty;
    try level(reader, &items, value, count, at, 0);
    if (menu.problem(items.items)) |p| {
        var buf: [128]u8 = undefined;
        var w: std.Io.Writer = .fixed(&buf);
        p.fault.say(&w, p.index) catch {};
        return reader.fail(value, "{s}", .{w.buffered()});
    }
    return items.items;
}

/// Whether there is a comment anywhere in `node`
pub fn hasComment(node: Node) bool {
    if (syntax.is(node, "comment")) return true;
    for (0..ts.ts_node_child_count(node)) |i| {
        if (hasComment(ts.ts_node_child(node, @intCast(i)))) return true;
    }
    return false;
}

fn level(reader: *Reader, out: *std.ArrayList(menu.Item), value: Node, count: ?Node, at: Node, depth: u8) read.Error!void {
    if (depth > menu.max_depth) return reader.fail(value, "the menu is more than {d} levels deep", .{menu.max_depth + 1});
    const braces = try listOf(reader, value);
    const node_type = switch (reader.language) {
        .zig => "anonymous_struct_initializer",
        .c => "initializer_list",
    };
    var nodes: []const Node = undefined;
    _ = try reader.list(braces, node_type, "a menu", &nodes);
    try countOf(reader, count, nodes.len, at, depth);
    for (nodes) |node| {
        var values: []const Node = undefined;
        const init = try reader.init(try fieldsOf(reader, node, "a menu item"), "a menu item", &values);
        var item: menu.Item = .{ .depth = depth };
        var sub: ?Node = null;
        var sub_count: ?Node = null;
        for (init.entries, values) |entry, v| switch (entry.field) {
            .text => item.text = try reader.string(v),
            .letter => item.letter = literal.readLetter(reader.text(v)) catch return reader.fail(v, "a letter is a letter or digit in quotes, 'F', not {s}", .{reader.text(v)}),
            .shortcut => item.shortcut = try shortcutOf(reader, v),
            .separator => item.separator = try reader.boolean(v),
            .click => item.click = try reader.handler(v),
            .items => sub = v,
            .count => sub_count = v,
            else => return reader.fail(v, "a menu item has no field \"{t}\"", .{entry.field}),
        };
        const index = out.items.len;
        try out.append(reader.arena, item);
        if (sub) |s| {
            try level(reader, out, s, sub_count, node, depth + 1);
            if (out.items.len == index + 1) return reader.fail(s, "a submenu has no items; leave .items out for none", .{});
        } else if (sub_count) |c| return reader.fail(c, "a menu item without .items has no .count", .{});
    }
}

/// The node whose children are the braces of the struct literal `node`
fn fieldsOf(reader: *Reader, node: Node, what: []const u8) read.Error!Node {
    return switch (reader.language) {
        .zig => if (syntax.is(node, "anonymous_struct_initializer")) childOf(node, "initializer_list") orelse reader.fail(node, "{s} is a struct literal, .{{ ... }}", .{what}) else reader.fail(node, "{s} is a struct literal, .{{ ... }}, not {s}", .{ what, reader.text(node) }),
        .c => if (syntax.is(node, "initializer_list")) node else reader.fail(node, "{s} is in braces, {{ ... }}, not {s}", .{ what, reader.text(node) }),
    };
}

/// A shortcut: its key, and whether Ctrl, Shift and Alt are held
fn shortcutOf(reader: *Reader, node: Node) read.Error!keys.Shortcut {
    var values: []const Node = undefined;
    const init = try reader.init(try fieldsOf(reader, node, "a shortcut"), "a shortcut", &values);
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

/// The first named child of `node` of the grammar's type `name`
fn childOf(node: Node, name: []const u8) ?Node {
    for (0..ts.ts_node_named_child_count(node)) |i| {
        const c = ts.ts_node_named_child(node, @intCast(i));
        if (syntax.is(c, name)) return c;
    }
    return null;
}
