//! Reading a form's file with tree-sitter: the enumeration of its controls,
//! the table and the description, and nothing else. What the two languages
//! share is here; where each finds those three is in `read_c.zig` and
//! `read_zig.zig`, and their literals in `literal.zig`. The reader never
//! guesses: anything it cannot read is an error naming the line.

const std = @import("std");

const Form = @import("../form/Form.zig");
const kinds = @import("../form/kinds.zig");
const Layout = @import("Layout.zig");
const Source = @import("Source.zig");
const literal = @import("literal.zig");
const read_c = @import("read_c.zig");
const read_menu = @import("read_menu.zig");
const read_pages = @import("read_pages.zig");
const read_zig = @import("read_zig.zig");
const standard = @import("standard.zig");
const syntax = @import("syntax.zig");

const ts = syntax.ts;
const Node = ts.TSNode;
const Part = Layout.Part;
const Field = Layout.Field;

/// What keeps a form's file from being read, and where
pub const Diagnostic = struct {
    part: Part = .body,
    line: u32 = 0,
    message: []const u8 = "",
};

pub const Error = error{ Unreadable, OutOfMemory };

/// The form in `texts` (`Layout.Part`'s order; Zig's header is empty), and
/// where each part of it is; everything is allocated in `arena`. On
/// `error.Unreadable`, `diagnostic` says why.
pub fn read(arena: std.mem.Allocator, language: syntax.Language, texts: [2][]const u8, diagnostic: *Diagnostic) Error!Source {
    var reader: Reader = .{ .arena = arena, .language = language, .texts = texts, .diagnostic = diagnostic };
    var trees: [2]?*ts.TSTree = .{ null, null };
    defer for (trees) |tree| if (tree) |t| ts.ts_tree_delete(t);
    var roots: [2]Node = undefined;
    const parts: []const Part = if (language == .c) &.{ .body, .header } else &.{.body};
    for (parts) |part| {
        const tree = syntax.parse(language, texts[@backingInt(part)]) catch {
            diagnostic.* = .{ .part = part, .line = 1, .message = "tree-sitter could not parse the file" };
            return error.Unreadable;
        };
        trees[@backingInt(part)] = tree;
        roots[@backingInt(part)] = ts.ts_tree_root_node(tree);
        reader.part = part;
        if (syntax.firstError(roots[@backingInt(part)])) |bad| return reader.fail(bad, "a syntax error", .{});
    }
    const found = switch (language) {
        .zig => try read_zig.find(&reader, roots[0]),
        .c => try read_c.find(&reader, roots[0], roots[1]),
    };
    return reader.source(&found);
}

/// The three parts of a form, as each language's finder gives them
pub const Found = struct {
    names: Layout.List,
    /// The names' nodes, in order (C's without the count)
    name_nodes: []const Node,
    names_part: Part,
    rows: Layout.List,
    row_nodes: []const Node,
    /// The rows' struct literals, whose fields the reader reads
    row_lists: []const Node,
    designators: []const Layout.Span = &.{},
    description: Node,
    description_part: Part,
    prefix: []const u8 = "",
    prototypes: []const Layout.Prototype = &.{},
    prototype_anchor: u32 = 0,
    /// C: the names the files declare besides the controls, the count and the handlers
    c_names: []const []const u8 = &.{},
};

/// A tab order's list as each language's finder gives it
pub const TabList = struct { list: Layout.List, names: []const Node };

/// What the language finders share: the text, the arena, and the errors
pub const Reader = struct {
    arena: std.mem.Allocator,
    language: syntax.Language,
    texts: [2][]const u8,
    diagnostic: *Diagnostic,
    /// The part whose nodes are being read
    part: Part = .body,

    /// Says what is wrong at `node`
    pub fn fail(self: *Reader, node: Node, comptime fmt: []const u8, args: anytype) Error {
        self.diagnostic.* = .{
            .part = self.part,
            .line = syntax.line(node),
            .message = try self.arena.print(fmt, args),
        };
        return error.Unreadable;
    }

    pub fn text(self: *const Reader, node: Node) []const u8 {
        return syntax.text(self.texts[@backingInt(self.part)], node);
    }

    pub fn span(node: Node) Layout.Span {
        return .{ .start = ts.ts_node_start_byte(node), .end = ts.ts_node_end_byte(node) };
    }

    /// The list in braces that are children of `node`, and the nodes of
    /// type `item` in it; anything but those and comments is an error
    pub fn list(self: *Reader, node: Node, item: []const u8, what: []const u8, nodes: *[]const Node) Error!Layout.List {
        var open: ?u32 = null;
        var close: ?u32 = null;
        var spans: std.ArrayList(Layout.Span) = .empty;
        var found: std.ArrayList(Node) = .empty;
        for (try syntax.children(self.arena, node)) |child| {
            if (syntax.is(child, "{")) {
                open = ts.ts_node_end_byte(child);
            } else if (syntax.is(child, "}")) {
                close = ts.ts_node_start_byte(child);
            } else if (open != null and close == null) {
                if (syntax.is(child, item)) {
                    try spans.append(self.arena, span(child));
                    try found.append(self.arena, child);
                } else if (ts.ts_node_is_named(child) and !syntax.is(child, "comment")) {
                    return self.fail(child, "{s} holds something RIPTIDE does not read: {s}", .{ what, self.text(child) });
                }
            }
        }
        const o = open orelse return self.fail(node, "{s} has no braces", .{what});
        const c = close orelse return self.fail(node, "{s} has no closing brace", .{what});
        nodes.* = found.items;
        return .{ .part = self.part, .open = o, .close = c, .items = spans.items };
    }

    /// The fields of the struct literal whose braces are children of
    /// `node`, and their values' nodes, in the same order
    pub fn init(self: *Reader, node: Node, what: []const u8, values: *[]const Node) Error!Layout.Init {
        const field_type = switch (self.language) {
            .zig => "assignment_expression",
            .c => "initializer_pair",
        };
        var items: []const Node = undefined;
        const braces = try self.list(node, field_type, what, &items);
        const entries = try self.arena.alloc(Layout.Entry, items.len);
        const nodes = try self.arena.alloc(Node, items.len);
        for (items, entries, nodes, 0..) |item, *entry, *value, i| {
            const name_node, value.* = try self.fieldParts(item, what);
            const name = self.text(name_node);
            const f = std.meta.stringToEnum(Field, name) orelse return self.fail(item, "{s} has no field \"{s}\"", .{ what, name });
            for (entries[0..i]) |*earlier| {
                if (earlier.field == f) return self.fail(item, "{s} has the field \"{s}\" twice", .{ what, name });
            }
            entry.* = .{ .field = f, .whole = span(item), .value = span(value.*) };
        }
        values.* = nodes;
        return .{ .part = self.part, .open = braces.open, .close = braces.close, .entries = entries };
    }

    /// A field's name and value: Zig's `.name = value`, C's `.name = value`
    fn fieldParts(self: *Reader, item: Node, what: []const u8) Error!struct { Node, Node } {
        switch (self.language) {
            .zig => {
                const left = syntax.field(item, "left") orelse return self.fail(item, "{s} has a field RIPTIDE does not read", .{what});
                const right = syntax.field(item, "right") orelse return self.fail(item, "{s} has a field with no value", .{what});
                if (!syntax.is(left, "field_expression") or syntax.field(left, "object") != null) return self.fail(item, "{s} has a field RIPTIDE does not read: {s}", .{ what, self.text(left) });
                const member = syntax.field(left, "member") orelse return self.fail(item, "{s} has a field with no name", .{what});
                return .{ member, right };
            },
            .c => {
                const value = syntax.field(item, "value") orelse return self.fail(item, "{s} has a field with no value", .{what});
                const designator = syntax.field(item, "designator") orelse return self.fail(item, "{s} has a value with no field's name", .{what});
                if (!syntax.is(designator, "field_designator") or ts.ts_node_named_child_count(designator) != 1) return self.fail(item, "{s} has a field RIPTIDE does not read: {s}", .{ what, self.text(designator) });
                return .{ ts.ts_node_named_child(designator, 0), value };
            },
        }
    }

    /// The node whose children are the braces of the struct literal `node`
    pub fn structOf(self: *Reader, node: Node, what: []const u8) Error!Node {
        return switch (self.language) {
            .zig => if (syntax.is(node, "anonymous_struct_initializer")) syntax.childOf(node, "initializer_list") orelse self.fail(node, "{s} is a struct literal, .{{ ... }}", .{what}) else self.fail(node, "{s} is a struct literal, .{{ ... }}, not {s}", .{ what, self.text(node) }),
            .c => if (syntax.is(node, "initializer_list")) node else self.fail(node, "{s} is in braces, {{ ... }}, not {s}", .{ what, self.text(node) }),
        };
    }

    /// An anchor: Zig's `.{ .right = true, .bottom = true }`, C's
    /// `RIPTIDE_ANCHOR_RIGHT | RIPTIDE_ANCHOR_BOTTOM` or 0
    fn anchor(self: *Reader, node: Node) Error!kinds.Anchor {
        var out: kinds.Anchor = .{};
        switch (self.language) {
            .zig => {
                var values: []const Node = undefined;
                const literal_fields = try self.init(try self.structOf(node, "an anchor"), "an anchor", &values);
                for (literal_fields.entries, values) |entry, v| switch (entry.field) {
                    inline .left, .top, .right, .bottom, .none => |f| @field(out, @tagName(f)) = try self.boolean(v),
                    else => return self.fail(v, "an anchor has no field \"{t}\"", .{entry.field}),
                };
            },
            .c => if (!std.mem.eql(u8, self.text(node), "0")) try self.cAnchor(node, &out),
        }
        return out;
    }

    // C: the flags of an anchor joined by `|`
    fn cAnchor(self: *Reader, node: Node, out: *kinds.Anchor) Error!void {
        if (syntax.is(node, "binary_expression")) {
            const op = syntax.field(node, "operator") orelse return self.fail(node, "an anchor is its sides joined by |", .{});
            if (!std.mem.eql(u8, self.text(op), "|")) return self.fail(node, "an anchor is its sides joined by |, not {s}", .{self.text(op)});
            for ([_][]const u8{ "left", "right" }) |side| {
                const part = syntax.field(node, side) orelse return self.fail(node, "an anchor is its sides joined by |", .{});
                try self.cAnchor(part, out);
            }
            return;
        }
        const flag = literal.readAnchorFlag(self.text(node)) catch return self.fail(node, "an anchor is " ++ literal.anchor_prefix ++ "LEFT, TOP, RIGHT, BOTTOM or NONE joined by |, not {s}", .{self.text(node)});
        switch (flag) {
            inline else => |f| @field(out, @tagName(f)) = true,
        }
    }

    pub fn string(self: *Reader, node: Node) Error![]const u8 {
        const string_type = switch (self.language) {
            .zig => "string",
            .c => "string_literal",
        };
        if (!syntax.is(node, string_type)) return self.fail(node, "a string was expected, not {s}", .{self.text(node)});
        return literal.readString(self.arena, self.language, self.text(node)) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            error.NotAWideString => self.fail(node, "C's text is a wide string, L\"...\"", .{}),
            error.NotUtf8 => self.fail(node, "the text is not UTF-8", .{}),
            else => self.fail(node, "an escape RIPTIDE does not read: {s}", .{self.text(node)}),
        };
    }

    pub fn number(self: *Reader, comptime T: type, node: Node) Error!T {
        const ok = syntax.is(node, "integer") or syntax.is(node, "number_literal") or syntax.is(node, "unary_expression");
        if (!ok) return self.fail(node, "a whole number was expected, not {s}", .{self.text(node)});
        return literal.readNumber(T, self.text(node)) catch |err| switch (err) {
            error.OutOfRange => self.fail(node, "{s} is out of range", .{self.text(node)}),
            else => self.fail(node, "a whole number in decimal was expected, not {s}", .{self.text(node)}),
        };
    }

    pub fn boolean(self: *Reader, node: Node) Error!bool {
        return literal.readBoolean(self.text(node)) catch self.fail(node, "true or false was expected, not {s}", .{self.text(node)});
    }

    fn kind(self: *Reader, node: Node) Error!kinds.Kind {
        return literal.readKind(self.language, self.text(node)) catch self.fail(node, "no kind of control is named {s}", .{self.text(node)});
    }

    /// The name of the function an event's value names
    pub fn handler(self: *Reader, node: Node) Error![]const u8 {
        const t = self.text(node);
        const function = switch (self.language) {
            .zig => if (syntax.is(node, "field_expression") and std.mem.startsWith(u8, t, literal.handlers_name ++ ".")) t[literal.handlers_name.len + 1 ..] else "",
            .c => if (syntax.is(node, "identifier") and !std.mem.eql(u8, t, "NULL")) t else "",
        };
        if (!Form.isName(function)) {
            return switch (self.language) {
                .zig => self.fail(node, "an event names a function of the handlers' file, handlers.NAME, not {s}", .{t}),
                .c => self.fail(node, "an event names a function, not {s}; leave the field out for none", .{t}),
            };
        }
        return function;
    }

    /// The control a row says
    fn control(self: *Reader, node: Node, fields: *const Layout.Init, values: []const Node, name: []const u8, id: u32) Error!Form.Control {
        var c: Form.Control = .{ .id = id, .kind = .label, .name = name, .width = 0, .height = 0 };
        var has_kind = false;
        var has_size: u2 = 0;
        var page_count: ?Node = null;
        var has_maximum = false;
        for (fields.entries, values) |entry, value| switch (entry.field) {
            .kind => {
                c.kind = try self.kind(value);
                has_kind = true;
            },
            .text => c.text = try self.string(value),
            .image => c.image = try self.string(value),
            .x => c.x = try self.number(i16, value),
            .y => c.y = try self.number(i16, value),
            .width => {
                c.width = try self.number(u16, value);
                has_size += 1;
            },
            .height => {
                c.height = try self.number(u16, value);
                has_size += 1;
            },
            .disabled => c.flags.setPresent(.disabled, try self.boolean(value)),
            .hidden => c.flags.setPresent(.hidden, try self.boolean(value)),
            .read_only => c.flags.setPresent(.read_only, try self.boolean(value)),
            .password => c.flags.setPresent(.password, try self.boolean(value)),
            .multiline => c.flags.setPresent(.multiline, try self.boolean(value)),
            .default_button => c.flags.setPresent(.default_button, try self.boolean(value)),
            .sorted => c.flags.setPresent(.sorted, try self.boolean(value)),
            .alignment => c.alignment = literal.readTag(kinds.Alignment, self.language, self.text(value)) catch return self.fail(value, "an alignment is left, center or right, not {s}", .{self.text(value)}),
            .anchor => c.anchor = try self.anchor(value),
            .dock => c.dock = literal.readDock(self.language, self.text(value)) catch return self.fail(value, "a dock is none, top, bottom, left, right or fill, not {s}", .{self.text(value)}),
            .pages => c.pages = try read_pages.pages(self, value),
            .page_count => page_count = value,
            .tab => c.tab = try read_pages.tab(self, value),
            .page => c.page = try self.number(u16, value),
            .minimum => c.minimum = try self.number(i32, value),
            .maximum => {
                c.maximum = try self.number(i32, value);
                has_maximum = true;
            },
            .value => c.value = try self.number(i32, value),
            inline .click, .change, .select, .double_click, .got_focus, .lost_focus, .key_down, .character => |f| c.handlers.set(@field(kinds.Event, @tagName(f)), try self.handler(value)),
            .left, .top, .right, .bottom, .none, .title, .icon, .letter, .shortcut, .key, .ctrl, .shift, .alt, .separator, .items, .min_width, .min_height, .load, .resize, .closing, .menu, .menu_count, .controls, .count, .tab_order, .tab_count => return self.fail(value, "a row has no field \"{t}\"", .{entry.field}),
        };
        if (!has_kind) return self.fail(node, "the row of {s} has no kind", .{name});
        if (has_size != 2) return self.fail(node, "the row of {s} needs its width and height", .{name});
        try read_pages.count(self, page_count, c.pages.len, node);
        // C's missing maximum is 0, which the standard file takes as 100 with a minimum of 0
        if (!has_maximum and self.language == .c and c.minimum != 0) c.maximum = 0;
        if (Form.controlProblem(&c)) |p| return self.fail(node, "{f}", .{p});
        return c;
    }

    /// The IDs of the controls the tab order names, each of them once
    fn tabOrder(self: *Reader, names: []const Node, controls: []const Form.Control, at: Node) Error![]const u32 {
        const ids = try self.arena.alloc(u32, names.len);
        for (names, ids, 0..) |node, *id, k| {
            const name = self.text(node);
            const index = for (controls, 0..) |*c, i| {
                if (std.mem.eql(u8, c.name, name)) break i;
            } else return self.fail(node, "the tab order names {s}, which is no control", .{name});
            id.* = controls[index].id;
            for (ids[0..k]) |earlier| {
                if (earlier == id.*) return self.fail(node, "the tab order names {s} twice", .{name});
            }
        }
        for (controls) |*c| {
            if (std.mem.findScalar(u32, ids, c.id) == null) return self.fail(at, "the tab order leaves out {s}; it names each control once", .{c.name});
        }
        return ids;
    }

    /// C: the tab order's count is the number of its names
    fn tabCount(self: *Reader, ids: ?[]const u32, count: ?Node, at: Node) Error!void {
        if (self.language != .c) {
            if (count) |node| return self.fail(node, "Zig's form has no field \"tab_count\"", .{});
            return;
        }
        const order = ids orelse {
            if (count) |node| return self.fail(node, "the form has no tab order for .tab_count to count", .{});
            return;
        };
        const node = count orelse return self.fail(at, "the form's tab order has its count, .tab_count = {d}", .{order.len});
        if (try self.number(u32, node) != order.len) return self.fail(node, "the tab order names {d} controls, so .tab_count = {d}", .{ order.len, order.len });
    }

    /// Reads the rows and the description into the form
    fn source(self: *Reader, found: *const Found) Error!Source {
        self.part = found.names_part;
        const names = try self.arena.alloc([]const u8, found.name_nodes.len);
        for (found.name_nodes, names) |node, *name| {
            name.* = self.text(node);
            if (!Form.isName(name.*)) return self.fail(node, "\"{s}\" cannot be a control's name in C and Zig", .{name.*});
        }
        self.part = found.rows.part;
        if (found.row_nodes.len != names.len) {
            const at = if (found.row_nodes.len > names.len) found.row_nodes[names.len] else found.description;
            return self.fail(at, "the table has {d} rows and the enumeration {d} names", .{ found.row_nodes.len, names.len });
        }
        const controls = try self.arena.alloc(Form.Control, names.len);
        const inits = try self.arena.alloc(Layout.Init, names.len);
        for (found.row_nodes, found.row_lists, controls, inits, names, 0..) |row, braces, *c, *in, name, i| {
            var values: []const Node = undefined;
            in.* = try self.init(braces, "a row", &values);
            c.* = try self.control(row, in, values, name, @intCast(i));
            for (controls[0..i]) |*earlier| {
                if (std.mem.eql(u8, earlier.name, name)) return self.fail(row, "two controls are named {s}", .{name});
            }
        }
        if (controls.len > Form.max_controls) return self.fail(found.description, "more than {d} controls", .{Form.max_controls});
        const rows: Form = .{ .controls = controls };
        for (found.row_nodes, 0..) |row, i| {
            if (rows.pageProblem(i)) |p| return self.fail(row, "{f}", .{p});
        }

        self.part = found.description_part;
        var values: []const Node = undefined;
        const description = try self.init(found.description, "the form's description", &values);
        var form: Form = .{ .controls = controls, .prefix = found.prefix };
        var tab_value: ?Node = null;
        var tab_count: ?Node = null;
        var menu_value: ?Node = null;
        var menu_count: ?Node = null;
        for (description.entries, values) |entry, value| switch (entry.field) {
            .title => form.title = try self.string(value),
            .icon => {
                form.icon = try self.string(value);
                if (form.icon.len != 0 and !Form.resource_paths.isPath(form.icon, .icon)) return self.fail(value, "{f}", .{Form.Problem{ .bad_icon = {} }});
            },
            .width => form.width = try self.number(u16, value),
            .height => form.height = try self.number(u16, value),
            .min_width => form.min_width = try self.number(u16, value),
            .min_height => form.min_height = try self.number(u16, value),
            inline .load, .resize, .closing => |f| form.handlers.set(@field(kinds.FormEvent, @tagName(f)), try self.handler(value)),
            // the finders checked them
            .controls, .count => {},
            .tab_order => tab_value = value,
            .tab_count => tab_count = value,
            .menu => menu_value = value,
            .menu_count => menu_count = value,
            else => return self.fail(value, "the form's description has no field \"{t}\"", .{entry.field}),
        };
        var tab_list: ?Layout.List = null;
        var tab_names: []const Layout.Span = &.{};
        if (tab_value) |value| {
            const found_list = switch (self.language) {
                .zig => try read_zig.tabList(self, value),
                .c => try read_c.tabList(self, value),
            };
            form.tab_order = try self.tabOrder(found_list.names, controls, value);
            tab_list = found_list.list;
            const spans = try self.arena.alloc(Layout.Span, found_list.names.len);
            for (found_list.names, spans) |node, *s| s.* = span(node);
            tab_names = spans;
        }
        try self.tabCount(form.tab_order, tab_count, found.description);
        const menu_read: ?read_menu.Read = if (menu_value) |value| try read_menu.readMenu(self, value, menu_count, found.description) else null;
        if (menu_read) |m| {
            form.menu = m.items;
        } else if (menu_count) |node| return self.fail(node, "the form has no menu for .menu_count to count", .{});
        if (self.language == .c) {
            if (form.cClash(.{ .own = found.c_names, .standard = &standard.c_names })) |clash| {
                const at = clash.control orelse return self.fail(found.description, "{f}", .{Form.Problem{ .c_clash = clash }});
                self.part = found.rows.part;
                return self.fail(found.row_nodes[at], "{f}", .{Form.Problem{ .c_clash = clash }});
            }
        }
        return .{
            .language = self.language,
            .texts = self.texts,
            .form = form,
            .layout = .{
                .names = found.names,
                .rows = found.rows,
                .row_inits = inits,
                .designators = found.designators,
                .description = description,
                .tab_order = tab_list,
                .tab_names = tab_names,
                .prototypes = found.prototypes,
                .prototype_anchor = found.prototype_anchor,
                .menu = if (menu_read) |m| m.list else null,
                .menu_items = if (menu_read) |m| m.layout else &.{},
            },
            .c_names = found.c_names,
        };
    }
};

/// The end of the line `at` is on, after its line break (or the end of the text)
pub fn lineEnd(text: []const u8, at: usize) u32 {
    const nl = std.mem.findScalarPos(u8, text, at, '\n') orelse return @intCast(text.len);
    return @intCast(nl + 1);
}

/// The start of the line `at` is on
pub fn lineStart(text: []const u8, at: usize) u32 {
    const nl = std.mem.findScalarLast(u8, text[0..at], '\n') orelse return 0;
    return @intCast(nl + 1);
}
