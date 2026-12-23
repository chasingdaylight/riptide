//! Markdown read into blocks for a view to draw (riptide#524), by
//! tree-sitter's Markdown grammar: its block grammar finds the headings,
//! lists, quotes, fences and tables, and its inline grammar what a
//! paragraph has. What it does not know stays as it was written.

const std = @import("std");
const ts = @import("tree_sitter");

const Allocator = std.mem.Allocator;

pub const Style = packed struct(u8) {
    strong: bool = false,
    emphasis: bool = false,
    strike: bool = false,
    code: bool = false,
    link: bool = false,
    /// What is said beside the text: a link's target.
    aside: bool = false,
    _: u2 = 0,
};

/// Text in one style; `"\n"` alone is a line break the text asks for.
pub const Span = struct { text: []const u8, style: Style = .{} };

pub const Kind = enum {
    paragraph,
    heading,
    /// `text` holds its lines.
    code,
    /// `text` holds its rows, their columns aligned.
    table,
    rule,
    /// The space between two blocks.
    gap,
};

pub const Block = struct {
    kind: Kind,
    /// How many quotes and lists it is in.
    quotes: u8 = 0,
    lists: u8 = 0,
    /// Its list item's mark, on the item's first block.
    marker: []const u8 = "",
    /// A heading's, 1 to 6.
    level: u8 = 0,
    /// A fence's, as written.
    language: []const u8 = "",
    spans: []const Span = &.{},
    text: []const u8 = "",
};

const Where = struct { quotes: u8 = 0, lists: u8 = 0 };

const Reader = struct {
    arena: Allocator,
    source: []const u8,
    inline_parser: *ts.TSParser,
    out: std.ArrayList(Block) = .empty,
    /// The mark of a list item whose first block has not come yet.
    marker: []const u8 = "",

    fn add(self: *Reader, where: Where, made: Block) Allocator.Error!void {
        var b = made;
        b.quotes = where.quotes;
        b.lists = where.lists;
        b.marker = self.marker;
        self.marker = "";
        try self.out.append(self.arena, b);
    }

    fn children(self: *Reader, n: ts.TSNode, where: Where, spaced: bool) Allocator.Error!void {
        // a quote's first block is spaced as the quote
        var first = std.mem.eql(u8, typeOf(n), "block_quote");
        for (0..ts.ts_node_child_count(n)) |i| {
            const c = ts.ts_node_child(n, @intCast(i));
            if (!isBlock(typeOf(c))) continue;
            // the section's first block is spaced from the section before
            const section = std.mem.eql(u8, typeOf(c), "section");
            if (spaced and !first and !section and self.out.items.len != 0 and self.marker.len == 0) try self.out.append(self.arena, .{ .kind = .gap, .quotes = where.quotes, .lists = where.lists });
            first = false;
            try self.block(c, where);
        }
    }

    fn block(self: *Reader, n: ts.TSNode, where: Where) Allocator.Error!void {
        const t = typeOf(n);
        const eql = std.mem.eql;
        if (eql(u8, t, "document") or eql(u8, t, "section")) return self.children(n, where, true);
        if (eql(u8, t, "paragraph")) return self.add(where, .{ .kind = .paragraph, .spans = try self.inlineOf(n) });
        if (eql(u8, t, "atx_heading") or eql(u8, t, "setext_heading")) return self.heading(n, where);
        if (eql(u8, t, "block_quote")) return self.children(n, .{ .quotes = where.quotes +| 1, .lists = where.lists }, true);
        if (eql(u8, t, "list")) return self.children(n, .{ .quotes = where.quotes, .lists = where.lists +| 1 }, false);
        if (eql(u8, t, "list_item")) {
            self.marker = self.markerOf(n);
            try self.children(n, where, false);
            // an item with nothing in it yet
            if (self.marker.len != 0) try self.add(where, .{ .kind = .paragraph });
            return;
        }
        if (eql(u8, t, "fenced_code_block")) {
            var b: Block = .{ .kind = .code };
            for (0..ts.ts_node_child_count(n)) |i| {
                const c = ts.ts_node_child(n, @intCast(i));
                if (eql(u8, typeOf(c), "info_string")) b.language = firstWord(self.raw(c));
                if (eql(u8, typeOf(c), "code_fence_content")) b.text = trimEnd(try self.clean(c));
            }
            return self.add(where, b);
        }
        if (eql(u8, t, "indented_code_block")) return self.add(where, .{ .kind = .code, .text = trimEnd(unindented(try self.clean(n))) });
        if (eql(u8, t, "pipe_table")) return self.add(where, .{ .kind = .table, .text = try self.table(n) });
        if (eql(u8, t, "thematic_break")) return self.add(where, .{ .kind = .rule });
        // HTML, a link's definition, and the like: as written
        var spans: std.ArrayList(Span) = .empty;
        var it = std.mem.splitScalar(u8, trimEnd(try self.clean(n)), '\n');
        while (it.next()) |line| {
            if (spans.items.len != 0) try spans.append(self.arena, .{ .text = "\n" });
            try spans.append(self.arena, .{ .text = trimEnd(line) });
        }
        try self.add(where, .{ .kind = .paragraph, .spans = spans.items });
    }

    fn heading(self: *Reader, n: ts.TSNode, where: Where) Allocator.Error!void {
        var b: Block = .{ .kind = .heading, .level = 1 };
        for (0..ts.ts_node_child_count(n)) |i| {
            const c = ts.ts_node_child(n, @intCast(i));
            const t = typeOf(c);
            // atx_h2_marker, setext_h2_underline
            if (std.mem.find(u8, t, "_h")) |at| if (at + 2 < t.len and std.ascii.isDigit(t[at + 2])) {
                b.level = t[at + 2] - '0';
            };
            if (std.mem.eql(u8, t, "inline")) b.spans = try self.inlines(try self.clean(c));
            if (std.mem.eql(u8, t, "paragraph")) b.spans = try self.inlineOf(c);
        }
        try self.add(where, b);
    }

    fn markerOf(self: *Reader, n: ts.TSNode) []const u8 {
        var out: []const u8 = "\u{2022}";
        for (0..ts.ts_node_child_count(n)) |i| {
            const c = ts.ts_node_child(n, @intCast(i));
            const t = typeOf(c);
            if (std.mem.eql(u8, t, "list_marker_dot") or std.mem.eql(u8, t, "list_marker_parenthesis")) out = std.mem.trim(u8, self.raw(c), " \t");
            if (std.mem.startsWith(u8, t, "task_list_marker")) out = self.raw(c);
        }
        return out;
    }

    /// The rows of a table, each cell without its marks and padded to its
    /// column.
    fn table(self: *Reader, n: ts.TSNode) Allocator.Error![]const u8 {
        const arena = self.arena;
        var rows: std.ArrayList([]const []const u8) = .empty;
        var widths: std.ArrayList(usize) = .empty;
        for (0..ts.ts_node_child_count(n)) |i| {
            const r = ts.ts_node_child(n, @intCast(i));
            if (!std.mem.eql(u8, typeOf(r), "pipe_table_header") and !std.mem.eql(u8, typeOf(r), "pipe_table_row")) continue;
            var cells: std.ArrayList([]const u8) = .empty;
            for (0..ts.ts_node_child_count(r)) |k| {
                const c = ts.ts_node_child(r, @intCast(k));
                if (!std.mem.eql(u8, typeOf(c), "pipe_table_cell")) continue;
                var text: std.ArrayList(u8) = .empty;
                for (try self.inlines(std.mem.trim(u8, self.raw(c), " \t"))) |s| try text.appendSlice(arena, s.text);
                const w = columns(text.items);
                if (cells.items.len < widths.items.len) widths.items[cells.items.len] = @max(widths.items[cells.items.len], w) else try widths.append(arena, w);
                try cells.append(arena, text.items);
            }
            try rows.append(arena, cells.items);
        }
        var out: std.ArrayList(u8) = .empty;
        for (rows.items, 0..) |cells, i| {
            if (i != 0) try out.append(arena, '\n');
            for (cells, 0..) |c, k| {
                if (k != 0) try out.appendSlice(arena, " | ");
                try out.appendSlice(arena, c);
                if (k + 1 < cells.len) try out.appendNTimes(arena, ' ', widths.items[k] - columns(c));
            }
            if (i != 0) continue;
            try out.append(arena, '\n');
            for (widths.items, 0..) |w, k| {
                if (k != 0) try out.appendSlice(arena, "-+-");
                try out.appendNTimes(arena, '-', w);
            }
        }
        return out.items;
    }

    fn raw(self: *const Reader, n: ts.TSNode) []const u8 {
        return self.source[ts.ts_node_start_byte(n)..ts.ts_node_end_byte(n)];
    }

    /// The text of `n` without the marks its lines go on with in a quote or
    /// a list.
    fn clean(self: *Reader, n: ts.TSNode) Allocator.Error![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        var at: usize = ts.ts_node_start_byte(n);
        for (0..ts.ts_node_child_count(n)) |i| {
            const c = ts.ts_node_child(n, @intCast(i));
            if (!std.mem.eql(u8, typeOf(c), "block_continuation")) continue;
            try out.appendSlice(self.arena, self.source[at..ts.ts_node_start_byte(c)]);
            at = ts.ts_node_end_byte(c);
        }
        try out.appendSlice(self.arena, self.source[at..ts.ts_node_end_byte(n)]);
        return out.items;
    }

    fn inlineOf(self: *Reader, paragraph: ts.TSNode) Allocator.Error![]const Span {
        for (0..ts.ts_node_child_count(paragraph)) |i| {
            const c = ts.ts_node_child(paragraph, @intCast(i));
            if (std.mem.eql(u8, typeOf(c), "inline")) return self.inlines(try self.clean(c));
        }
        return &.{};
    }

    fn inlines(self: *Reader, text: []const u8) Allocator.Error![]const Span {
        const tree = ts.ts_parser_parse_string(self.inline_parser, null, text.ptr, @intCast(text.len)) orelse return self.arena.dupe(Span, &.{.{ .text = text }});
        defer ts.ts_tree_delete(tree);
        var r: Inline = .{ .arena = self.arena, .source = text };
        try r.within(ts.ts_tree_root_node(tree), .{});
        return r.done();
    }
};

const Inline = struct {
    arena: Allocator,
    source: []const u8,
    out: std.ArrayList(Span) = .empty,
    now: std.ArrayList(u8) = .empty,
    style: Style = .{},

    fn done(self: *Inline) Allocator.Error![]const Span {
        try self.flush();
        return self.out.items;
    }

    fn flush(self: *Inline) Allocator.Error!void {
        if (self.now.items.len != 0) try self.out.append(self.arena, .{ .text = self.now.items, .style = self.style });
        self.now = .empty;
    }

    fn put(self: *Inline, text: []const u8, style: Style) Allocator.Error!void {
        if (style != self.style) try self.flush();
        self.style = style;
        // a line's end is a space, and the next line's indentation none
        var it = std.mem.splitScalar(u8, text, '\n');
        var first = true;
        while (it.next()) |line| {
            if (!first) try self.now.append(self.arena, ' ');
            try self.now.appendSlice(self.arena, if (first) std.mem.trimEnd(u8, line, "\r") else std.mem.trim(u8, line, " \t\r"));
            // the space between a line's last word and what follows it
            if (!first and it.peek() == null and line.len != 0 and line[line.len - 1] == ' ' and std.mem.trim(u8, line, " ").len != 0) try self.now.append(self.arena, ' ');
            first = false;
        }
    }

    fn within(self: *Inline, n: ts.TSNode, style: Style) Allocator.Error!void {
        var at: usize = ts.ts_node_start_byte(n);
        for (0..ts.ts_node_child_count(n)) |i| {
            const c = ts.ts_node_child(n, @intCast(i));
            const min = ts.ts_node_start_byte(c);
            try self.put(self.source[at..@max(at, min)], style);
            try self.node(c, style);
            at = ts.ts_node_end_byte(c);
        }
        try self.put(self.source[at..ts.ts_node_end_byte(n)], style);
    }

    fn node(self: *Inline, n: ts.TSNode, outer: Style) Allocator.Error!void {
        const text = self.source[ts.ts_node_start_byte(n)..ts.ts_node_end_byte(n)];
        const t = typeOf(n);
        var style = outer;
        const eql = std.mem.eql;
        if (eql(u8, t, "emphasis_delimiter")) return;
        if (eql(u8, t, "strong_emphasis")) {
            style.strong = true;
            return self.within(n, style);
        }
        if (eql(u8, t, "emphasis")) {
            style.emphasis = true;
            return self.within(n, style);
        }
        if (eql(u8, t, "strikethrough")) {
            style.strike = true;
            return self.within(n, style);
        }
        if (eql(u8, t, "code_span")) {
            style.code = true;
            var ticks: usize = 0;
            while (ticks < text.len and text[ticks] == '`') ticks += 1;
            if (ticks * 2 > text.len) return self.put(text, outer);
            var code = text[ticks .. text.len - ticks];
            if (code.len > 2 and code[0] == ' ' and code[code.len - 1] == ' ' and std.mem.trim(u8, code, " ").len != 0) code = code[1 .. code.len - 1];
            return self.put(code, style);
        }
        if (eql(u8, t, "inline_link") or eql(u8, t, "image")) return self.link(n, outer);
        if (eql(u8, t, "uri_autolink") or eql(u8, t, "email_autolink")) {
            style.link = true;
            return self.put(std.mem.trim(u8, text, "<>"), style);
        }
        if (eql(u8, t, "backslash_escape")) return self.put(text[1..], style);
        if (eql(u8, t, "entity_reference") or eql(u8, t, "numeric_character_reference")) return self.put(try entity(self.arena, text), style);
        if (eql(u8, t, "hard_line_break")) {
            try self.flush();
            return self.out.append(self.arena, .{ .text = "\n" });
        }
        try self.put(text, style);
    }

    /// A link's text, or an image's description, then its target in
    /// parentheses where the text is not the target.
    fn link(self: *Inline, n: ts.TSNode, outer: Style) Allocator.Error!void {
        var style = outer;
        style.link = true;
        var said: []const u8 = "";
        var target: []const u8 = "";
        for (0..ts.ts_node_child_count(n)) |i| {
            const c = ts.ts_node_child(n, @intCast(i));
            const text = self.source[ts.ts_node_start_byte(c)..ts.ts_node_end_byte(c)];
            if (std.mem.eql(u8, typeOf(c), "link_text") or std.mem.eql(u8, typeOf(c), "image_description")) {
                said = text;
                try self.within(c, style);
            }
            if (std.mem.eql(u8, typeOf(c), "link_destination")) target = std.mem.trim(u8, text, "<>");
        }
        if (said.len == 0) return self.put(target, style);
        if (target.len == 0 or std.mem.eql(u8, said, target)) return;
        var aside = outer;
        aside.aside = true;
        try self.put(try self.arena.print(" ({s})", .{target}), aside);
    }
};

/// The character an entity stands for; one not known stays as it is.
fn entity(arena: Allocator, text: []const u8) Allocator.Error![]const u8 {
    // cspell:ignore apos nbsp mdash ndash
    const known = [_]struct { []const u8, []const u8 }{
        .{ "&amp;", "&" },          .{ "&lt;", "<" },   .{ "&gt;", ">" },            .{ "&quot;", "\"" },
        .{ "&apos;", "'" },         .{ "&nbsp;", " " }, .{ "&hellip;", "\u{2026}" }, .{ "&mdash;", "\u{2014}" },
        .{ "&ndash;", "\u{2013}" },
    };
    for (known) |k| if (std.mem.eql(u8, text, k[0])) return k[1];
    if (text.len < 4 or text[1] != '#') return text;
    const hex = text[2] == 'x' or text[2] == 'X';
    const c = std.fmt.parseInt(u21, text[if (hex) 3 else 2 .. text.len - 1], if (hex) 16 else 10) catch return text;
    if (c < ' ') return text;
    var buf: [4]u8 = undefined;
    const n = std.unicode.utf8Encode(c, &buf) catch return text;
    return arena.dupe(u8, buf[0..n]);
}

fn typeOf(n: ts.TSNode) []const u8 {
    return std.mem.span(ts.ts_node_type(n));
}

/// Whether a node of the type `t` is a block, and no mark of one.
fn isBlock(t: []const u8) bool {
    const marks = [_][]const u8{ "block_continuation", "block_quote_marker", "list_marker", "task_list_marker" };
    for (marks) |m| if (std.mem.startsWith(u8, t, m)) return false;
    return true;
}

fn trimEnd(text: []const u8) []const u8 {
    return std.mem.trimEnd(u8, text, "\r\n");
}

/// An indented block without its first line's indentation; the grammar
/// gives the other lines' as marks.
fn unindented(text: []const u8) []const u8 {
    if (std.mem.startsWith(u8, text, "\t")) return text[1..];
    var n: usize = 0;
    while (n < 4 and n < text.len and text[n] == ' ') n += 1;
    return text[n..];
}

fn firstWord(text: []const u8) []const u8 {
    var it = std.mem.tokenizeAny(u8, text, " \t{,");
    return it.next() orelse "";
}

fn columns(text: []const u8) usize {
    return std.unicode.utf8CountCodepoints(text) catch text.len;
}

fn parser(grammar: ?*const ts.TSLanguage) ?*ts.TSParser {
    const p = ts.ts_parser_new() orelse return null;
    if (!ts.ts_parser_set_language(p, grammar)) @panic("the Markdown grammar does not suit tree-sitter");
    return p;
}

/// The blocks of `source`, in `arena`, as is where it cannot be parsed.
/// Panics if the grammar does not suit the runtime, which the build fixes.
pub fn read(arena: Allocator, source: []const u8) Allocator.Error![]const Block {
    const blocks = parser(ts.tree_sitter_markdown()) orelse return error.OutOfMemory;
    defer ts.ts_parser_delete(blocks);
    const inlines = parser(ts.tree_sitter_markdown_inline()) orelse return error.OutOfMemory;
    defer ts.ts_parser_delete(inlines);
    // the block grammar ends a block at a line's end
    const text = if (std.mem.endsWith(u8, source, "\n")) source else try std.mem.concat(arena, u8, &.{ source, "\n" });
    const tree = ts.ts_parser_parse_string(blocks, null, text.ptr, @intCast(text.len)) orelse return arena.dupe(Block, &.{.{ .kind = .code, .text = source }});
    defer ts.ts_tree_delete(tree);
    var r: Reader = .{ .arena = arena, .source = text, .inline_parser = inlines };
    try r.block(ts.ts_tree_root_node(tree), .{});
    return r.out.items;
}

test {
    _ = @import("_test/markdown.zig");
}
