//! Tests: the parts of a Markdown text in other languages, and its folds.

const std = @import("std");
const text = @import("rstd").text;
const syntax = @import("../__root__.zig");

const testing = std.testing;
const Buffer = text.Buffer;
const Layers = syntax.Layers;
const Syntax = syntax.Syntax;

const source =
    \\# Title *one*
    \\
    \\> A quote with `code`
    \\> on two lines.
    \\>
    \\> ```zig
    \\> const a = 1;
    \\> const b = 2;
    \\> ```
    \\
    \\## Part
    \\
    \\```python
    \\x = 1
    \\```
    \\
    \\| a | *b* |
    \\| - | --- |
    \\| 1 | 2 |
    \\
;

const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    queries: syntax.Queries,
    buf: Buffer,
    s: Syntax,

    fn init(src: []const u8) !Fixture {
        var buf: Buffer = try .initText(testing.allocator, src);
        errdefer buf.deinit();
        buf.track_changes = true;
        return .{ .arena = .init(testing.allocator), .queries = .init(testing.allocator), .buf = buf, .s = try .init(.markdown) };
    }

    fn deinit(self: *Fixture) void {
        self.s.deinit();
        self.buf.deinit();
        self.queries.deinit();
        self.arena.deinit();
    }

    fn parts(self: *Fixture) ![]Layers.Part {
        try self.s.update(&self.buf);
        const q = (try self.queries.get(.markdown, .injections)) orelse return error.NoQuery;
        return Layers.find(self.arena.allocator(), self.s.tree orelse return error.NoTree, &self.buf, q, .{ .min = 0, .max = self.buf.len() });
    }
};

fn only(parts: []const Layers.Part, language: syntax.Language) !Layers.Part {
    var found: ?Layers.Part = null;
    for (parts) |p| if (p.language == language) {
        if (found != null) return error.MoreThanOne;
        found = p;
    };
    return found orelse error.NoPart;
}

test "syntax layers: a fence's code without a quote's marks; a language not known has none" {
    var fx: Fixture = try .init(source);
    defer fx.deinit();
    const all = try fx.parts();
    const fence = try only(all, .zig);
    // the headings, the paragraph and the table's four cells
    var inlines: usize = 0;
    for (all) |p| inlines += @intFromBool(p.language == .markdown_inline);
    try testing.expectEqual(@as(usize, 7), inlines);
    var layers: Layers = .init(testing.allocator);
    defer layers.deinit();
    layers.begin();
    const l = (try layers.get(&fx.buf, fence)) orelse return error.NoTree;
    const q = (try fx.queries.get(.zig, .highlights)) orelse return error.NoQuery;
    const caps = try Syntax.capturesIn(l.tree, fx.arena.allocator(), &l.buf, q, .{ .min = 0, .max = l.buf.len() });
    var keywords: usize = 0;
    for (caps) |c| {
        const own = try l.buf.slice(fx.arena.allocator(), c.range);
        try testing.expect(std.mem.findScalar(u8, own, '>') == null);
        keywords += @intFromBool(std.mem.eql(u8, own, "const"));
    }
    try testing.expect(keywords >= 2);
}

test "syntax layers: a tree is kept while its text is, wherever it is" {
    var fx: Fixture = try .init(source);
    defer fx.deinit();
    var layers: Layers = .init(testing.allocator);
    defer layers.deinit();
    layers.begin();
    const first = (try layers.get(&fx.buf, try only(try fx.parts(), .zig))) orelse return error.NoTree;
    try fx.buf.replace(.{ .min = 0, .max = 0 }, "Before.\n\n");
    layers.begin();
    try testing.expectEqual(first, (try layers.get(&fx.buf, try only(try fx.parts(), .zig))) orelse return error.NoTree);
    try testing.expectEqual(@as(usize, 1), layers.list.items.len);
    const all = try fx.buf.slice(fx.arena.allocator(), .{ .min = 0, .max = fx.buf.len() });
    const at = std.mem.find(u8, all, "1;") orelse return error.NoText;
    try fx.buf.replace(.{ .min = at, .max = at + 1 }, "3");
    const changed = (try layers.get(&fx.buf, try only(try fx.parts(), .zig))) orelse return error.NoTree;
    try testing.expect(changed != first);
}

test "syntax: a Markdown text folds by its headings and fences, blank lines left in view" {
    var fx: Fixture = try .init(source);
    defer fx.deinit();
    try fx.s.update(&fx.buf);
    const q = (try fx.queries.get(.markdown, .folds)) orelse return error.NoQuery;
    try testing.expectEqualSlices(Syntax.Fold, &.{
        .{ .row = 0, .last = 18 },
        .{ .row = 5, .last = 8 },
        .{ .row = 10, .last = 18 },
        .{ .row = 12, .last = 14 },
    }, try fx.s.folds(fx.arena.allocator(), &fx.buf, q));
}

test "syntax: underlined Markdown headings fold as marked ones do, and end their folds" {
    var fx: Fixture = try .init(
        \\Title
        \\=====
        \\
        \\Text.
        \\
        \\Part
        \\----
        \\
        \\a
        \\
        \\### Deep
        \\
        \\b
        \\
        \\## Next
        \\
        \\> Quoted
        \\> ------
        \\> c
        \\
        \\Last
        \\----
        \\
    );
    defer fx.deinit();
    try fx.s.update(&fx.buf);
    const q = (try fx.queries.get(.markdown, .folds)) orelse return error.NoQuery;
    try testing.expectEqualSlices(Syntax.Fold, &.{
        .{ .row = 0, .last = 21 },
        .{ .row = 5, .last = 12 },
        .{ .row = 10, .last = 12 },
        .{ .row = 14, .last = 18 },
        // the quote's heading ends with the quote, and the last has
        // nothing under it
        .{ .row = 16, .last = 18 },
    }, try fx.s.folds(fx.arena.allocator(), &fx.buf, q));
}

test "syntax: the languages a fence names" {
    const from = syntax.Language.fromName;
    try testing.expectEqual(syntax.Language.zig, from("zig").?);
    try testing.expectEqual(syntax.Language.c, from("C").?);
    try testing.expectEqual(syntax.Language.markdown, from("md").?);
    try testing.expectEqual(syntax.Language.markdown_inline, from("markdown_inline").?);
    try testing.expect(from("") == null);
    try testing.expect(from("a language with a very long name indeed") == null);
}
