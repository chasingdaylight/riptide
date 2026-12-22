//! Where C's form files have their parts. The source holds the table,
//! `RiptideControl NAME_controls[NAME_COUNT] = { [NAME_X] = { ... }, ... }`,
//! and the description, `RiptideFormDesc NAME_form = { ... }`; the header
//! holds the enumeration, whose last name is the table's size, and the
//! handlers' declarations.

const std = @import("std");

const Layout = @import("Layout.zig");
const read = @import("read.zig");
const syntax = @import("syntax.zig");

const ts = syntax.ts;
const Node = ts.TSNode;
const Reader = read.Reader;

pub const table_type = "RiptideControl";
pub const description_type = "RiptideFormDesc";
pub const instance_type = "RiptideForm";

pub fn find(reader: *Reader, body: Node, header: Node) read.Error!read.Found {
    reader.part = .body;
    var table: ?Node = null;
    var description: ?Node = null;
    for (try syntax.children(reader.arena, body)) |decl| {
        if (!syntax.is(decl, "declaration")) continue;
        const declarator = syntax.field(decl, "declarator") orelse continue;
        if (!syntax.is(declarator, "init_declarator")) continue;
        if (isType(reader, decl, table_type)) table = declarator;
        if (isType(reader, decl, description_type)) description = declarator;
    }
    const at_start = ts.ts_node_child(body, 0);
    const table_node = table orelse return reader.fail(at_start, "the file has no table, static const " ++ table_type ++ " NAME_controls[NAME_COUNT] = {{ ... }}", .{});
    const description_node = description orelse return reader.fail(at_start, "the file has no form, const " ++ description_type ++ " NAME_form = {{ ... }}", .{});

    // the table's name and size
    const array = syntax.field(table_node, "declarator") orelse return reader.fail(table_node, "the table is not an array", .{});
    if (!syntax.is(array, "array_declarator")) return reader.fail(table_node, "the table is not an array", .{});
    const table_name = reader.text(syntax.field(array, "declarator") orelse return reader.fail(array, "the table has no name", .{}));
    const size = syntax.field(array, "size") orelse return reader.fail(array, "the table's size is the enumeration's last name, [NAME_COUNT]", .{});
    if (!syntax.is(size, "identifier")) return reader.fail(size, "the table's size is the enumeration's last name, not {s}", .{reader.text(size)});
    const count = reader.text(size);

    const rows_value = syntax.field(table_node, "value") orelse return reader.fail(table_node, "the table has no rows", .{});
    if (!syntax.is(rows_value, "initializer_list")) return reader.fail(rows_value, "the table is {{ rows }}", .{});
    var row_nodes: []const Node = undefined;
    const rows = try reader.list(rows_value, "initializer_pair", "the table", &row_nodes);
    const row_lists = try reader.arena.alloc(Node, row_nodes.len);
    const designators = try reader.arena.alloc(Layout.Span, row_nodes.len);
    const designator_names = try reader.arena.alloc([]const u8, row_nodes.len);
    for (row_nodes, row_lists, designators, designator_names) |row, *braces, *designator, *name| {
        const d = syntax.field(row, "designator") orelse return reader.fail(row, "a row begins with its name, [NAME_X] = {{ ... }}", .{});
        if (!syntax.is(d, "subscript_designator") or ts.ts_node_named_child_count(d) != 1) return reader.fail(row, "a row begins with its name, [NAME_X] = {{ ... }}", .{});
        const id = ts.ts_node_named_child(d, 0);
        if (!syntax.is(id, "identifier")) return reader.fail(row, "a row begins with its name, not {s}", .{reader.text(d)});
        designator.* = Reader.span(id);
        name.* = reader.text(id);
        braces.* = syntax.field(row, "value") orelse return reader.fail(row, "a row has no fields", .{});
        if (!syntax.is(braces.*, "initializer_list")) return reader.fail(braces.*, "a row is {{ fields }}, not {s}", .{reader.text(braces.*)});
    }

    const description_declarator = syntax.field(description_node, "declarator") orelse return reader.fail(description_node, "the form has no name", .{});
    const description_name = reader.text(description_declarator);

    // the description names the table and its size
    const description_value = syntax.field(description_node, "value") orelse return reader.fail(description_node, "the form has no fields", .{});
    if (!syntax.is(description_value, "initializer_list")) return reader.fail(description_value, "the form is {{ fields }}", .{});
    var values: []const Node = undefined;
    const init = try reader.init(description_value, "the form's description", &values);
    var names_table = false;
    var names_count = false;
    for (init.entries, values) |entry, value| switch (entry.field) {
        .controls => {
            if (!std.mem.eql(u8, reader.text(value), table_name)) return reader.fail(value, "the form's controls are its table, {s}", .{table_name});
            names_table = true;
        },
        .count => {
            if (!std.mem.eql(u8, reader.text(value), count)) return reader.fail(value, "the form's count is the table's size, {s}", .{count});
            names_count = true;
        },
        else => {},
    };
    if (!names_table or !names_count) return reader.fail(description_value, "the form names its table and its size: .controls = {s}, .count = {s}", .{ table_name, count });

    // the header: the enumeration that ends with the count, and the handlers' declarations
    reader.part = .header;
    var scan: Scan = .{ .reader = reader, .count = count };
    try scan.walk(header);
    const enumeration = scan.enumeration orelse return reader.fail(ts.ts_node_child(header, 0), "the header has no enumeration ending with {s}", .{count});
    var items: []const Node = undefined;
    const names = try reader.list(enumeration, "enumerator", "the enumeration", &items);
    const name_nodes = try reader.arena.alloc(Node, items.len - 1);
    for (items[0 .. items.len - 1], name_nodes, 0..) |item, *name, i| {
        if (syntax.field(item, "value") != null) return reader.fail(item, "a control's name has no value: {s}", .{reader.text(item)});
        name.* = syntax.field(item, "name") orelse return reader.fail(item, "a name was expected", .{});
        if (i < designator_names.len and !std.mem.eql(u8, reader.text(name.*), designator_names[i])) {
            reader.part = .body;
            return reader.fail(row_nodes[i], "the rows are in the enumeration's order: {s} here, {s} expected", .{ designator_names[i], reader.text(name.*) });
        }
    }
    if (syntax.field(items[items.len - 1], "value") != null) return reader.fail(items[items.len - 1], "the count has no value of its own", .{});
    const anchor = if (scan.prototypes.items.len > 0)
        scan.prototypes.items[scan.prototypes.items.len - 1].line.end
    else
        scan.extern_end orelse return reader.fail(enumeration, "the header declares no form, extern const " ++ description_type ++ " NAME_form;", .{});
    return .{
        .names = names,
        .name_nodes = name_nodes,
        .names_part = .header,
        .rows = rows,
        .row_nodes = row_nodes,
        .row_lists = row_lists,
        .designators = designators,
        .description = description_value,
        .description_part = .body,
        .prefix = if (std.mem.endsWith(u8, count, "COUNT")) count[0 .. count.len - "COUNT".len] else "",
        .prototypes = scan.prototypes.items,
        .prototype_anchor = anchor,
        .c_names = try own(reader.arena, &.{ table_name, description_name }, scan.defines.items),
    };
}

/// The names the form's files declare besides its controls, count and handlers
fn own(arena: std.mem.Allocator, body: []const []const u8, defines: []const []const u8) error{OutOfMemory}![]const []const u8 {
    const all = try arena.alloc([]const u8, body.len + defines.len);
    @memcpy(all[0..body.len], body);
    @memcpy(all[body.len..], defines);
    return all;
}

/// Whether the declaration's type is the type named `name`
fn isType(reader: *Reader, decl: Node, name: []const u8) bool {
    const t = syntax.field(decl, "type") orelse return false;
    return syntax.is(t, "type_identifier") and std.mem.eql(u8, reader.text(t), name);
}

/// What the header's top level holds, inside its include guard
const Scan = struct {
    reader: *Reader,
    count: []const u8,
    enumeration: ?Node = null,
    prototypes: std.ArrayList(Layout.Prototype) = .empty,
    /// The names of the header's macros, its guard among them
    defines: std.ArrayList([]const u8) = .empty,
    /// The end of the line of `extern const RiptideFormDesc NAME_form;`
    extern_end: ?u32 = null,

    fn walk(self: *Scan, node: Node) read.Error!void {
        const text = self.reader.texts[@backingInt(Layout.Part.header)];
        for (try syntax.children(self.reader.arena, node)) |c| {
            if (syntax.is(c, "preproc_ifdef") or syntax.is(c, "preproc_if")) {
                try self.walk(c);
            } else if (syntax.is(c, "preproc_def")) {
                if (syntax.field(c, "name")) |name| try self.defines.append(self.reader.arena, self.reader.text(name));
            } else if (syntax.is(c, "enum_specifier")) {
                self.enumerationOf(c);
            } else if (syntax.is(c, "declaration")) {
                if (syntax.field(c, "type")) |t| {
                    if (syntax.is(t, "enum_specifier")) self.enumerationOf(t);
                }
                const declarator = syntax.field(c, "declarator") orelse continue;
                if (syntax.is(declarator, "function_declarator")) {
                    const name = syntax.field(declarator, "declarator") orelse continue;
                    try self.prototypes.append(self.reader.arena, .{
                        .name = self.reader.text(name),
                        .line = .{ .start = read.lineStart(text, ts.ts_node_start_byte(c)), .end = read.lineEnd(text, ts.ts_node_end_byte(c)) },
                    });
                } else if (isType(self.reader, c, description_type)) {
                    self.extern_end = read.lineEnd(text, ts.ts_node_end_byte(c));
                }
            }
        }
    }

    fn enumerationOf(self: *Scan, specifier: Node) void {
        const body = syntax.field(specifier, "body") orelse return;
        const n = ts.ts_node_named_child_count(body);
        // the last named child may be a comment
        var i = n;
        while (i > 0) {
            i -= 1;
            const last = ts.ts_node_named_child(body, i);
            if (!syntax.is(last, "enumerator")) continue;
            const name = syntax.field(last, "name") orelse return;
            if (std.mem.eql(u8, self.reader.text(name), self.count)) self.enumeration = body;
            return;
        }
    }
};

/// The tab order's list, `(const int[]){NAME, ...}`, and its names' nodes
pub fn tabList(reader: *Reader, value: Node) read.Error!read.TabList {
    const usage = "the tab order is (const int[]){{NAME, ...}}";
    if (!syntax.is(value, "compound_literal_expression")) return reader.fail(value, usage ++ ", not {s}", .{reader.text(value)});
    const t = syntax.field(value, "type") orelse return reader.fail(value, usage, .{});
    var words = std.mem.tokenizeAny(u8, reader.text(t), " \t\r\n");
    for ([_][]const u8{ "const", "int[]" }) |want| {
        const got = words.next() orelse return reader.fail(t, usage, .{});
        if (!std.mem.eql(u8, got, want)) return reader.fail(t, usage ++ ", not ({s})", .{reader.text(t)});
    }
    if (words.next() != null) return reader.fail(t, usage ++ ", not ({s})", .{reader.text(t)});
    const braces = syntax.field(value, "value") orelse return reader.fail(value, usage, .{});
    var items: []const Node = undefined;
    const list = try reader.list(braces, "identifier", "the tab order", &items);
    return .{ .list = list, .names = items };
}
