//! Where Zig's form file has its parts: `const Control = enum { ... }` and
//! `const form: riptide_form.Form = .{ ..., .controls = &.{ rows } }`

const std = @import("std");

const read = @import("read.zig");
const syntax = @import("syntax.zig");

const ts = syntax.ts;
const Node = ts.TSNode;
const Reader = read.Reader;

pub fn find(reader: *Reader, root: Node) read.Error!read.Found {
    var names_decl: ?Node = null;
    var form_decl: ?Node = null;
    for (try syntax.children(reader.arena, root)) |decl| {
        if (!syntax.is(decl, "variable_declaration")) continue;
        const name = ts.ts_node_named_child(decl, 0);
        if (std.mem.eql(u8, reader.text(name), "Control")) names_decl = decl;
        if (std.mem.eql(u8, reader.text(name), "form")) form_decl = decl;
    }
    const at_start = ts.ts_node_child(root, 0);
    const names_node = names_decl orelse return reader.fail(at_start, "the file has no enumeration of its controls, pub const Control = enum {{ ... }}", .{});
    const form_node = form_decl orelse return reader.fail(at_start, "the file has no form, pub const form: riptide_form.Form = .{{ ... }}", .{});

    const enumeration = child(names_node, "enum_declaration") orelse return reader.fail(names_node, "Control is not an enumeration", .{});
    var name_items: []const Node = undefined;
    var names = try reader.list(enumeration, "container_field", "Control", &name_items);
    if (name_items.len == 1 and syntax.isEmptyField(name_items[0])) {
        name_items = &.{};
        names.items = &.{};
    }
    const name_nodes = try reader.arena.alloc(Node, name_items.len);
    for (name_items, name_nodes) |item, *name| {
        if (ts.ts_node_named_child_count(item) != 1) return reader.fail(item, "a name of Control has a type or a value: {s}", .{reader.text(item)});
        name.* = ts.ts_node_named_child(item, 0);
    }

    const literal = child(form_node, "anonymous_struct_initializer") orelse return reader.fail(form_node, "form is not a struct literal, .{{ ... }}", .{});
    const description = child(literal, "initializer_list") orelse return reader.fail(literal, "form is not a struct literal", .{});
    var values: []const Node = undefined;
    const init = try reader.init(description, "the form's description", &values);
    var controls: ?Node = null;
    for (init.entries, values) |entry, value| switch (entry.field) {
        .controls => controls = value,
        .count => return reader.fail(value, "Zig's form has no field \"count\"", .{}),
        else => {},
    };
    const table = controls orelse return reader.fail(form_node, "the form has no table, .controls = &.{{ ... }}", .{});
    const rows_literal = rowsLiteral(table) orelse return reader.fail(table, "the table is &.{{ rows }}, not {s}", .{reader.text(table)});
    var rows_items: []const Node = undefined;
    const rows = try reader.list(rows_literal, "anonymous_struct_initializer", "the table", &rows_items);
    const row_lists = try reader.arena.alloc(Node, rows_items.len);
    for (rows_items, row_lists) |row, *braces| {
        braces.* = child(row, "initializer_list") orelse return reader.fail(row, "a row is not a struct literal", .{});
    }
    return .{
        .names = names,
        .name_nodes = name_nodes,
        .names_part = .body,
        .rows = rows,
        .row_nodes = rows_items,
        .row_lists = row_lists,
        .description = description,
        .description_part = .body,
    };
}

/// The initializer list of `&.{ ... }`
pub fn rowsLiteral(node: Node) ?Node {
    if (!syntax.is(node, "unary_expression")) return null;
    const operand = syntax.field(node, "argument") orelse return null;
    // the operator is the first child: `&`
    if (!syntax.is(ts.ts_node_child(node, 0), "&")) return null;
    if (!syntax.is(operand, "anonymous_struct_initializer")) return null;
    return child(operand, "initializer_list");
}

/// The first named child of `node` of the grammar's type `name`
fn child(node: Node, name: []const u8) ?Node {
    for (0..ts.ts_node_named_child_count(node)) |i| {
        const c = ts.ts_node_named_child(node, @intCast(i));
        if (syntax.is(c, name)) return c;
    }
    return null;
}

/// What Zig's description says its tab order with
pub const tab_order_function = "riptide_form.tabOrder";

/// The tab order's list, `riptide_form.tabOrder(Control, &.{ .name, ... })`,
/// and its names' nodes
pub fn tabList(reader: *Reader, value: Node) read.Error!read.TabList {
    const usage = "the tab order is " ++ tab_order_function ++ "(Control, &.{{ .NAME, ... }})";
    if (!syntax.is(value, "call_expression")) return reader.fail(value, usage ++ ", not {s}", .{reader.text(value)});
    const function = syntax.field(value, "function") orelse return reader.fail(value, usage, .{});
    if (!std.mem.eql(u8, reader.text(function), tab_order_function)) return reader.fail(value, usage ++ ", not {s}", .{reader.text(value)});
    var args: [2]Node = undefined;
    var n: usize = 0;
    for (0..ts.ts_node_named_child_count(value)) |i| {
        const arg = ts.ts_node_named_child(value, @intCast(i));
        if (ts.ts_node_eq(arg, function) or syntax.is(arg, "comment")) continue;
        if (n == args.len) return reader.fail(arg, usage, .{});
        args[n] = arg;
        n += 1;
    }
    if (n != 2 or !std.mem.eql(u8, reader.text(args[0]), "Control")) return reader.fail(value, usage, .{});
    const names_literal = rowsLiteral(args[1]) orelse return reader.fail(args[1], usage ++ ", not {s}", .{reader.text(value)});
    var items: []const Node = undefined;
    const list = try reader.list(names_literal, "field_expression", "the tab order", &items);
    const names = try reader.arena.alloc(Node, items.len);
    for (items, names) |item, *name| {
        if (syntax.field(item, "object") != null) return reader.fail(item, "the tab order names controls, .NAME, not {s}", .{reader.text(item)});
        name.* = syntax.field(item, "member") orelse return reader.fail(item, "the tab order names controls, .NAME", .{});
    }
    return .{ .list = list, .names = names };
}
