//! A document's colors and indentation from its syntax: the theme's code
//! colors of tree-sitter's capture names, as the RAD Debugger colors its
//! tokens (`RD_CodeColorSlot`), and the indentation of the grammar's
//! indents query.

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
/// whose queries are Neovim's, the last.
fn spans(ctx: *anyopaque, arena: Allocator, _: *const text.Buffer, range: Range) Allocator.Error![]const Span {
    const d = docOf(ctx);
    const s = if (d.syntax) |*s| s else return &.{};
    if (!try updated(s, &d.buf)) return &.{};
    const q = (try d.queries.get(s.language, .highlights)) orelse return &.{};
    const caps = try s.captures(arena, &d.buf, q, range);
    return painted(arena, s.language, q, caps, range);
}

/// The colors of `caps`, the captures of `q` in `range`.
fn painted(arena: Allocator, language: syntax.Language, q: *const syntax.Query, caps: []const syntax.Syntax.Capture, range: Range) Allocator.Error![]const Span {
    const n: usize = @intCast(range.len());
    const paint = try arena.alloc(?CodeColor, n);
    @memset(paint, null);
    const first_wins = language == .c;
    var last: Range = .{ .min = 1, .max = 0 };
    var last_painted = false;
    for (caps) |c| {
        const same = c.range.min == last.min and c.range.max == last.max;
        if (!same) last_painted = false;
        last = c.range;
        if (first_wins and same and last_painted) continue;
        const color = colorOf(q.captureName(c.id)) orelse continue;
        const lo: usize = @intCast(@max(c.range.min, range.min) - range.min);
        const hi: usize = @intCast(@min(c.range.max, range.max) -| range.min);
        if (hi > lo) @memset(paint[lo..hi], color);
        last_painted = true;
    }
    return editor.fromPaint(arena, range.min, paint);
}

/// The colors of `code`, in the language a Markdown fence names; none for
/// one RIPTIDE has no grammar of.
pub fn ofText(arena: Allocator, queries: *syntax.Queries, name: []const u8, code: []const u8) Allocator.Error![]const Span {
    // a fence names a language as its files' extension does
    const language = syntax.Language.fromPath(try std.mem.concat(arena, u8, &.{ "x.", name })) orelse return &.{};
    const q = (try queries.get(language, .highlights)) orelse return &.{};
    var buf: text.Buffer = try .initText(arena, code);
    defer buf.deinit();
    var s = syntax.Syntax.init(language) catch return &.{};
    defer s.deinit();
    s.async_min_bytes = std.math.maxInt(u64);
    if (!try updated(&s, &buf)) return &.{};
    const all: Range = .{ .min = 0, .max = buf.len() };
    return painted(arena, language, q, try s.captures(arena, &buf, q, all), all);
}

/// The editor's folder of `d`; null without a grammar. C's folds query is
/// RIPTIDE's own, Zig's its grammar's.
pub fn folder(d: *Document) ?editor.Folder {
    if (d.syntax == null) return null;
    return .{ .ctx = d, .folds = folds };
}

/// The folds of the text, read again when it changes; none where the tree
/// cannot be had.
fn folds(ctx: *anyopaque, arena: Allocator, buf: *text.Buffer) Allocator.Error![]const editor.Fold {
    const d = docOf(ctx);
    const s = if (d.syntax) |*s| s else return &.{};
    if (!try updated(s, &d.buf)) return &.{};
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
