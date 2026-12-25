//! Reading a tab control's pages and the page a control is on: Zig's
//! `.pages = &.{ "General", "Advanced" }` and `.tab = @backingInt(Control.tabs1), .page = 1`,
//! C's `.pages = (const WCHAR *[]){L"General", L"Advanced"}` with
//! `.page_count`, and `.tab = HELLO_TABS1, .page = 1`.

const std = @import("std");

const literal = @import("literal.zig");
const read = @import("read.zig");
const read_zig = @import("read_zig.zig");
const syntax = @import("syntax.zig");

const ts = syntax.ts;
const Node = ts.TSNode;
const Reader = read.Reader;

/// The titles of a tab control's pages
pub fn pages(reader: *Reader, value: Node) read.Error![]const []const u8 {
    const braces, const item = switch (reader.language) {
        .zig => .{ read_zig.rowsLiteral(value) orelse return reader.fail(value, "the pages are &.{{ \"TITLE\", ... }}, not {s}", .{reader.text(value)}), "string" },
        .c => .{ try cList(reader, value), "string_literal" },
    };
    var nodes: []const Node = undefined;
    _ = try reader.list(braces, item, "the pages", &nodes);
    if (nodes.len == 0) return reader.fail(value, "a tab control has pages; leave .pages out for none", .{});
    const titles = try reader.arena.alloc([]const u8, nodes.len);
    for (nodes, titles) |node, *title| title.* = try reader.string(node);
    return titles;
}

// C: the braces of `(const WCHAR *[]){ ... }`
fn cList(reader: *Reader, value: Node) read.Error!Node {
    const usage = "the pages are (" ++ literal.pages_type ++ "){{L\"TITLE\", ...}}";
    if (!syntax.is(value, "compound_literal_expression")) return reader.fail(value, usage ++ ", not {s}", .{reader.text(value)});
    const t = syntax.field(value, "type") orelse return reader.fail(value, usage, .{});
    if (!sameWords(reader.text(t), literal.pages_type)) return reader.fail(t, usage ++ ", not ({s})", .{reader.text(t)});
    return syntax.field(value, "value") orelse reader.fail(value, usage, .{});
}

// whether the two say the same but for spaces
fn sameWords(a: []const u8, b: []const u8) bool {
    var x: [64]u8 = undefined;
    var y: [64]u8 = undefined;
    const p = words(&x, a) orelse return false;
    const q = words(&y, b) orelse return false;
    return std.mem.eql(u8, p, q);
}

// a type's words and punctuation, one space between each; null when too long for `buf`
fn words(buf: *[64]u8, text: []const u8) ?[]const u8 {
    var w: std.Io.Writer = .fixed(buf);
    var space = false;
    for (text) |c| {
        const apart = std.mem.findScalar(u8, "*[]", c) != null;
        if (std.ascii.isWhitespace(c) or apart) space = w.end != 0;
        if (std.ascii.isWhitespace(c)) continue;
        if (space) w.writeByte(' ') catch return null;
        w.writeByte(c) catch return null;
        space = apart;
    }
    return w.buffered();
}

/// The name of the tab control a row names
pub fn tab(reader: *Reader, value: Node) read.Error![]const u8 {
    switch (reader.language) {
        .c => {
            if (!syntax.is(value, "identifier")) return reader.fail(value, "a tab control is named by its control's name, not {s}", .{reader.text(value)});
            return reader.text(value);
        },
        .zig => {
            const usage = "a tab control is named " ++ literal.place_function ++ "(Control.NAME)";
            if (!syntax.is(value, "builtin_function")) return reader.fail(value, usage ++ ", not {s}", .{reader.text(value)});
            const function = syntax.childOf(value, "builtin_identifier") orelse return reader.fail(value, usage, .{});
            if (!std.mem.eql(u8, reader.text(function), literal.place_function)) return reader.fail(value, usage ++ ", not {s}", .{reader.text(value)});
            const args = syntax.childOf(value, "arguments") orelse return reader.fail(value, usage, .{});
            var arg: ?Node = null;
            for (0..ts.ts_node_named_child_count(args)) |i| {
                const node = ts.ts_node_named_child(args, @intCast(i));
                if (syntax.is(node, "comment")) continue;
                if (arg != null) return reader.fail(value, usage, .{});
                arg = node;
            }
            const name = arg orelse return reader.fail(value, usage, .{});
            const object = syntax.field(name, "object") orelse return reader.fail(value, usage ++ ", not {s}", .{reader.text(value)});
            if (!syntax.is(name, "field_expression") or !std.mem.eql(u8, reader.text(object), "Control")) return reader.fail(value, usage ++ ", not {s}", .{reader.text(value)});
            const member = syntax.field(name, "member") orelse return reader.fail(value, usage, .{});
            return reader.text(member);
        },
    }
}

/// C: a tab control's count of pages is the number of its pages; Zig has none
pub fn count(reader: *Reader, node: ?Node, len: usize, at: Node) read.Error!void {
    if (reader.language == .zig) {
        if (node) |n| return reader.fail(n, "Zig's row has no field \"page_count\"", .{});
        return;
    }
    const n = node orelse {
        if (len != 0) return reader.fail(at, "the pages have their count, .page_count = {d}", .{len});
        return;
    };
    if (len == 0) return reader.fail(n, "the row has no pages for .page_count to count", .{});
    if (try reader.number(usize, n) != len) return reader.fail(n, "the row has {d} pages, so .page_count = {d}", .{ len, len });
}
