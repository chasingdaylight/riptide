//! A document's colors and indentation from its syntax: the theme's code
//! colors of tree-sitter's capture names, as the RAD Debugger colors its
//! tokens (`RD_CodeColorSlot`), and the indentation of the grammar's
//! indents query. A part in another language (a Markdown fence's code) is
//! colored over what is around it, by its own tree (`syntax.Layers`). The
//! same captures say which parts are comments, strings and prose, where
//! fewer characters are marked as unusual (#598).

const std = @import("std");
const text = @import("rstd").text;
const documents = @import("documents.zig");
const editor = @import("../ui/__root__.zig").editor;
const syntax = @import("../syntax/__root__.zig");

const Allocator = std.mem.Allocator;
const CodeColor = editor.CodeColor;
const Document = documents.Document;
const Range = text.Range;
const Span = editor.Span;

/// The color of a capture, by its name's first parts, the more specific
/// first; null for text left in the default color.
pub fn colorOf(name: []const u8) ?CodeColor {
    const table = [_]struct { []const u8, ?CodeColor }{
        .{ "variable.parameter", .local },
        .{ "variable.builtin", .keyword },
        .{ "variable", null },
        .{ "property", null },
        .{ "constant.builtin", .keyword },
        .{ "constant", .numeric },
        .{ "boolean", .keyword },
        .{ "number", .numeric },
        .{ "string", .string },
        .{ "character", .string },
        .{ "comment", .comment },
        .{ "keyword", .keyword },
        .{ "function.special", .meta },
        .{ "function", .symbol },
        .{ "label", .symbol },
        .{ "type", .type },
        .{ "module", .type },
        .{ "attribute", .meta },
        .{ "operator", .delimiter_or_operator },
        .{ "punctuation", .delimiter_or_operator },
        .{ "delimiter", .delimiter_or_operator },
        .{ "text.title", .symbol },
        .{ "text.literal", .string },
        .{ "text.uri", .meta },
        .{ "text.reference", .symbol },
        .{ "text.emphasis", .local },
        .{ "text.strong", .type },
    };
    for (table) |e| {
        if (std.mem.startsWith(u8, name, e[0]) and (name.len == e[0].len or name[e[0].len] == '.')) return e[1];
    }
    return null;
}

/// `s` brought up to `buf`; false where it cannot be parsed.
fn updated(s: *syntax.Syntax, buf: *text.Buffer) Allocator.Error!bool {
    s.update(buf) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.ParseFailed => false,
    };
    return true;
}

fn docOf(ctx: *anyopaque) *Document {
    return @ptrCast(@alignCast(ctx));
}

/// The editor's highlighter of `d`; null for a language it does not know.
pub fn highlighter(d: *Document) ?editor.Highlighter {
    if (d.syntax == null) return null;
    return .{ .ctx = d, .spans = spans };
}

/// The editor's indenter of `d`; null where its grammar has no indents.
pub fn indenter(d: *Document) ?editor.Indenter {
    const s = d.syntax orelse return null;
    if (s.language != .zig) return null;
    return .{ .ctx = d, .indent = indent };
}

/// The spans of `range`: the tree brought up to the text, then each
/// capture painted over those before it; for C, whose queries are
/// tree-sitter's own, the first capture of a node keeps it, and for Zig,
/// and Markdown, whose queries are Neovim's, the last.
fn spans(ctx: *anyopaque, arena: Allocator, _: *const text.Buffer, range: Range) Allocator.Error![]const Span {
    const d = docOf(ctx);
    const s = if (d.syntax) |*s| s else return &.{};
    if (!try updated(s, &d.buf)) return &.{};
    d.layers.begin();
    return painted(.{ .arena = arena, .queries = d.queries, .layers = &d.layers }, s, &d.buf, range);
}

/// Parts within parts further in than this keep the colors around them.
const max_depth = 3;

const Painter = struct {
    arena: Allocator,
    queries: *syntax.Queries,
    layers: *syntax.Layers,
    /// Every capture in its color, or comments, strings and prose in one.
    what: enum { colors, prose } = .colors,

    /// The color of what no capture is of, in `language`.
    fn ground(self: Painter, language: syntax.Language) ?CodeColor {
        return if (self.what == .prose and language.isProse()) .comment else null;
    }

    /// The color a capture paints with; null for one that paints nothing.
    fn colorOfCapture(self: Painter, name: []const u8, c: syntax.Syntax.Capture) ?CodeColor {
        return switch (self.what) {
            .colors => colorOf(name),
            .prose => if (isProse(name, c)) .comment else null,
        };
    }
};

/// The colors of `range` of `buf`, whose tree `s` has.
fn painted(p: Painter, s: *const syntax.Syntax, buf: *const text.Buffer, range: Range) Allocator.Error![]const Span {
    const tree = s.tree orelse return &.{};
    const paint = try p.arena.alloc(?CodeColor, @intCast(range.len()));
    @memset(paint, p.ground(s.language));
    try paintTree(p, s.language, tree, buf, range, paint, 0);
    return editor.fromPaint(p.arena, range.min, paint);
}

/// The comments, strings and prose of `d`, a Markdown text but its code
/// being prose; null for a language it does not know, all of it prose.
pub fn prose(d: *Document) ?editor.unusual.Prose {
    if (d.syntax == null) return null;
    return .{ .ctx = d, .ranges = proseRanges };
}

/// All of `range` until there is a tree.
fn proseRanges(ctx: *anyopaque, arena: Allocator, _: *const text.Buffer, range: Range) Allocator.Error![]const Range {
    const d = docOf(ctx);
    const s = if (d.syntax) |*s| s else return arena.dupe(Range, &.{range});
    if (!try updated(s, &d.buf) or s.tree == null) return arena.dupe(Range, &.{range});
    d.layers.begin();
    const found = try painted(.{ .arena = arena, .queries = d.queries, .layers = &d.layers, .what = .prose }, s, &d.buf, range);
    const out = try arena.alloc(Range, found.len);
    for (out, found) |*o, f| o.* = f.range;
    return out;
}

/// Whether the capture `c`, named `name`, is of a comment or a string: a
/// character's literal is one, which C's query has as a number, and the
/// string of Zig's `@"name"` is not.
fn isProse(name: []const u8, c: syntax.Syntax.Capture) bool {
    if (c.isIn("identifier", 2)) return false;
    if (std.mem.eql(u8, c.nodeType(), "char_literal")) return true;
    const kind = name[0 .. std.mem.findScalar(u8, name, '.') orelse name.len];
    for ([_][]const u8{ "comment", "string", "character" }) |k| if (std.mem.eql(u8, kind, k)) return true;
    return false;
}

/// Paints `paint`, a color for each byte of `range` of `buf`, by `tree`'s
/// captures, then by those of the parts in other languages, whose holes
/// keep the color they had.
fn paintTree(p: Painter, language: syntax.Language, tree: *const syntax.Syntax.Tree, buf: *const text.Buffer, range: Range, paint: []?CodeColor, depth: u8) Allocator.Error!void {
    if (try p.queries.get(language, .highlights)) |q| paintCaptures(p, language, q, try syntax.Syntax.capturesIn(tree, p.arena, buf, q, range), range, paint);
    if (depth == max_depth) return;
    const q = (try p.queries.get(language, .injections)) orelse return;
    for (try syntax.Layers.find(p.arena, tree, buf, q, range)) |part| {
        const layer = (try p.layers.get(buf, part)) orelse continue;
        const at: Range = .{ .min = @max(part.range.min, range.min), .max = @min(part.range.max, range.max) };
        if (at.max <= at.min) continue;
        const under = paint[@intCast(at.min - range.min)..@intCast(at.max - range.min)];
        const over = try p.arena.dupe(?CodeColor, under);
        if (p.what == .prose) @memset(over, p.ground(part.language));
        try paintTree(p, part.language, layer.tree, &layer.buf, .{ .min = at.min - part.range.min, .max = at.max - part.range.min }, over, depth + 1);
        var from = at.min;
        for (part.holes) |h| {
            const lo = std.math.clamp(h.min, from, at.max);
            @memcpy(under[@intCast(from - at.min)..@intCast(lo - at.min)], over[@intCast(from - at.min)..@intCast(lo - at.min)]);
            from = std.math.clamp(h.max, lo, at.max);
        }
        @memcpy(under[@intCast(from - at.min)..], over[@intCast(from - at.min)..]);
    }
}

/// Paints `caps`, the captures of `q` in `range`; `@none` takes the color
/// of what it is in away.
fn paintCaptures(p: Painter, language: syntax.Language, q: *const syntax.Query, caps: []const syntax.Syntax.Capture, range: Range, paint: []?CodeColor) void {
    const first_wins = language == .c;
    var last: Range = .{ .min = 1, .max = 0 };
    var last_painted = false;
    for (caps) |c| {
        const same = c.range.min == last.min and c.range.max == last.max;
        if (!same) last_painted = false;
        last = c.range;
        if (first_wins and same and last_painted) continue;
        const name = q.captureName(c.id);
        const color = p.colorOfCapture(name, c);
        if (color == null and (p.what == .prose or !std.mem.eql(u8, name, "none"))) continue;
        const lo: usize = @intCast(@max(c.range.min, range.min) - range.min);
        const hi: usize = @intCast(@min(c.range.max, range.max) -| range.min);
        if (hi > lo) @memset(paint[lo..hi], color);
        last_painted = true;
    }
}

/// The colors of `code`, in the language a Markdown fence names; none for
/// one RIPTIDE has no grammar of.
pub fn ofText(arena: Allocator, queries: *syntax.Queries, name: []const u8, code: []const u8) Allocator.Error![]const Span {
    const language = syntax.Language.fromName(name) orelse return &.{};
    var buf: text.Buffer = try .initText(arena, code);
    defer buf.deinit();
    var s = syntax.Syntax.init(language) catch return &.{};
    defer s.deinit();
    s.async_min_bytes = std.math.maxInt(u64);
    if (!try updated(&s, &buf)) return &.{};
    var layers: syntax.Layers = .init(arena);
    defer layers.deinit();
    return painted(.{ .arena = arena, .queries = queries, .layers = &layers }, &s, &buf, .{ .min = 0, .max = buf.len() });
}

/// The editor's folder of `d`; null without a grammar. C's and
/// Markdown's folds queries are RIPTIDE's own, Zig's its grammar's.
pub fn folder(d: *Document) ?editor.Folder {
    if (d.syntax == null) return null;
    return .{ .ctx = d, .folds = folds };
}

/// The folds of the text, read again when it changes; none where the tree
/// cannot be had, and null until there is the first.
fn folds(ctx: *anyopaque, arena: Allocator, buf: *text.Buffer) Allocator.Error!?[]const editor.Fold {
    const d = docOf(ctx);
    const s = if (d.syntax) |*s| s else return &.{};
    if (!try updated(s, &d.buf)) return &.{};
    if (s.tree == null) return null;
    if (d.folds_version == buf.version and d.folds_tree == s.generation) return d.folds;
    const q = (try d.queries.get(s.language, .folds)) orelse return &.{};
    const got = try s.folds(arena, &d.buf, q);
    const gpa = d.buf.gpa;
    const own = try gpa.alloc(editor.Fold, got.len);
    for (own, got) |*o, g| o.* = .{ .row = g.row, .last = g.last };
    gpa.free(d.folds);
    d.folds = own;
    d.folds_version = buf.version;
    d.folds_tree = s.generation;
    return own;
}

fn indent(ctx: *anyopaque, arena: Allocator, _: *const text.Buffer, at: u64, unit: []const u8) Allocator.Error!?[]const u8 {
    const d = docOf(ctx);
    const s = if (d.syntax) |*s| s else return null;
    if (!try updated(s, &d.buf)) return null;
    const q = (try d.queries.get(s.language, .indents)) orelse return null;
    return s.indentAt(arena, &d.buf, q, at, unit);
}
