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
const read_zig = @import("read_zig.zig");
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
};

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

    fn kind(self: *Reader, node: Node) Error!kinds.Kind {
        return literal.readKind(self.language, self.text(node)) catch self.fail(node, "no kind of control is named {s}", .{self.text(node)});
    }

    /// The name of the function an event's value names
    fn handler(self: *Reader, node: Node) Error![]const u8 {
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
        for (fields.entries, values) |entry, value| switch (entry.field) {
            .kind => {
                c.kind = try self.kind(value);
                has_kind = true;
            },
            .text => c.text = try self.string(value),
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
            .click => c.handlers.set(.click, try self.handler(value)),
            .change => c.handlers.set(.change, try self.handler(value)),
            .select => c.handlers.set(.select, try self.handler(value)),
            .title, .controls, .count => return self.fail(value, "a row has no field \"{t}\"", .{entry.field}),
        };
        if (!has_kind) return self.fail(node, "the row of {s} has no kind", .{name});
        if (has_size != 2) return self.fail(node, "the row of {s} needs its width and height", .{name});
        if (Form.controlProblem(&c)) |p| return self.fail(node, "{f}", .{p});
        return c;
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

        self.part = found.description_part;
        var values: []const Node = undefined;
        const description = try self.init(found.description, "the form's description", &values);
        var form: Form = .{ .controls = controls, .prefix = found.prefix };
        for (description.entries, values) |entry, value| switch (entry.field) {
            .title => form.title = try self.string(value),
            .width => form.width = try self.number(u16, value),
            .height => form.height = try self.number(u16, value),
            // the finders checked them
            .controls, .count => {},
            else => return self.fail(value, "the form's description has no field \"{t}\"", .{entry.field}),
        };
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
                .prototypes = found.prototypes,
                .prototype_anchor = found.prototype_anchor,
            },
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
