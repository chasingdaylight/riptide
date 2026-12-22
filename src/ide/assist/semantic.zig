//! Semantic tokens: the colors a language server gives the names of a
//! document, painted over tree-sitter's (`code_colors.zig`). They are asked
//! for as the text a view shows changes, one request at a time, and the
//! last answer is kept and moved with the text until the next comes.

const std = @import("std");
const rstd = @import("rstd");
const ask = @import("ask.zig");
const code_colors = @import("../code_colors.zig");
const sync = @import("../../lsp/sync.zig");
const ui = @import("../../ui/__root__.zig");
const Document = @import("../documents.zig").Document;
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;
const CodeColor = editor.CodeColor;
const Span = editor.Span;
const editor = ui.editor;
const text = rstd.text;
const tokens = rstd.lsp.tokens;

const none = std.math.maxInt(u64);

/// A document's tokens.
pub const Entry = struct {
    path: []u8,
    pending: ?ask.Pending = null,
    /// The text the last request was of, and its version.
    asked: []u8 = &.{},
    asked_version: u64 = none,
    /// The colors of the last answer, in `text`, the text at `version`.
    text: []u8 = &.{},
    version: u64 = none,
    spans: []Span = &.{},
    /// `spans` moved to the document's text at `moved_version`.
    moved: []Span = &.{},
    moved_version: u64 = none,

    fn deinit(self: *Entry, gpa: Allocator) void {
        gpa.free(self.path);
        gpa.free(self.asked);
        gpa.free(self.text);
        gpa.free(self.spans);
        gpa.free(self.moved);
    }
};

pub const Store = struct {
    list: std.ArrayList(Entry) = .empty,

    pub fn deinit(self: *Store, gpa: Allocator) void {
        for (self.list.items) |*e| e.deinit(gpa);
        self.list.deinit(gpa);
    }

    fn find(self: *Store, path: []const u8) ?*Entry {
        for (self.list.items) |*e| if (std.mem.eql(u8, e.path, path)) return e;
        return null;
    }
};

/// Asks again for every document's tokens, of a server started since; the
/// colors stay until the answers come.
pub fn forget(store: *Store) void {
    for (store.list.items) |*e| {
        e.asked_version = none;
        e.pending = null;
    }
}

/// The color of a token of type `name` with `modifiers`; null to keep
/// tree-sitter's.
pub fn colorOf(legend: tokens.Legend, name: []const u8, modifiers: u32) ?CodeColor {
    const table = [_]struct { []const u8, ?CodeColor }{
        .{ "namespace", .type },     .{ "type", .type },                      .{ "class", .type },
        .{ "enum", .type },          .{ "interface", .type },                 .{ "struct", .type },
        .{ "typeParameter", .type }, .{ "parameter", .local },                .{ "function", .symbol },
        .{ "method", .symbol },      .{ "label", .symbol },                   .{ "macro", .meta },
        .{ "decorator", .meta },     .{ "keyword", .keyword },                .{ "modifier", .keyword },
        .{ "comment", .comment },    .{ "string", .string },                  .{ "regexp", .string },
        .{ "number", .numeric },     .{ "operator", .delimiter_or_operator },
    };
    // clangd marks a function's own variables
    if (std.mem.eql(u8, name, "variable") and legend.has(modifiers, "functionScope")) return .local;
    for (table) |e| if (std.mem.eql(u8, name, e[0])) return e[1];
    return null;
}

/// Asks `doc`'s server for its tokens, where it gives them, the text has
/// changed since they were last asked for, and no request waits.
pub fn follow(fr: *Frame, arena: Allocator, doc: *Document) Allocator.Error!void {
    const s = ask.serverOf(fr, doc) orelse return;
    if ((try tokens.legend(arena, s.server.capabilities)) == null) return;
    const store = &fr.assist.semantic;
    const gpa = fr.assist.gpa;
    const e = store.find(doc.path) orelse blk: {
        const path = try gpa.dupe(u8, doc.path);
        errdefer gpa.free(path);
        try store.list.append(gpa, .{ .path = path });
        break :blk &store.list.items[store.list.items.len - 1];
    };
    if (e.pending != null or e.asked_version == doc.buf.version) return;
    const c = (try ask.current(fr, arena, doc)) orelse return;
    const asked = try doc.buf.slice(gpa, .{ .min = 0, .max = doc.buf.len() });
    errdefer gpa.free(asked);
    const id = (try c.server.request("textDocument/semanticTokens/full", .{ .textDocument = .{ .uri = c.uri } })) orelse return gpa.free(asked);
    gpa.free(e.asked);
    e.asked = asked;
    e.asked_version = doc.buf.version;
    e.pending = .{ .lang = c.lang, .id = id };
}

/// Takes the answers come, and forgets the documents no longer open.
pub fn poll(fr: *Frame) Allocator.Error!void {
    const store = &fr.assist.semantic;
    const gpa = fr.assist.gpa;
    var i: usize = 0;
    while (i < store.list.items.len) {
        const e = &store.list.items[i];
        if (fr.documents.find(e.path) == null) {
            if (e.pending) |p| try ask.cancel(fr, p);
            e.deinit(gpa);
            _ = store.list.swapRemove(i);
            continue;
        }
        i += 1;
        const p = e.pending orelse continue;
        var a = ask.take(fr, p) orelse {
            if (!ask.waiting(fr, p)) e.pending = null;
            continue;
        };
        defer a.deinit();
        e.pending = null;
        const server = fr.servers.get(p.lang) orelse continue;
        const arena = a.arena.allocator();
        const legend = (try tokens.legend(arena, server.capabilities)) orelse continue;
        const decoded = tokens.decode(arena, a.result) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.BadParams => continue,
        };
        var colored: std.ArrayList(Span) = .empty;
        defer colored.deinit(gpa);
        for (try tokens.place(arena, e.asked, decoded)) |t| {
            const color = colorOf(legend, legend.typeName(t.type), t.modifiers) orelse continue;
            try colored.append(gpa, .{ .range = .{ .min = t.min, .max = t.max }, .color = color });
        }
        const own = try colored.toOwnedSlice(gpa);
        gpa.free(e.spans);
        gpa.free(e.text);
        e.spans = own;
        e.text = e.asked;
        e.version = e.asked_version;
        e.asked = &.{};
        e.moved_version = none;
    }
}

/// The spans of `e` in `buf`'s text now: those before and after what
/// changed since they were given moved with it, those within it left out.
fn current(gpa: Allocator, e: *Entry, buf: *const text.Buffer) Allocator.Error![]const Span {
    if (e.version == buf.version) return e.spans;
    if (e.moved_version == buf.version) return e.moved;
    const now = try buf.slice(gpa, .{ .min = 0, .max = buf.len() });
    defer gpa.free(now);
    var out: std.ArrayList(Span) = .empty;
    errdefer out.deinit(gpa);
    if (sync.same(e.text, now)) |s| {
        const changed_end = e.text.len - s.tail;
        for (e.spans) |sp| {
            if (sp.range.max <= s.start) {
                try out.append(gpa, sp);
            } else if (sp.range.min >= changed_end) {
                const shift = @as(i64, @intCast(now.len)) - @as(i64, @intCast(e.text.len));
                try out.append(gpa, .{ .range = .{ .min = @intCast(@as(i64, @intCast(sp.range.min)) + shift), .max = @intCast(@as(i64, @intCast(sp.range.max)) + shift) }, .color = sp.color });
            }
        }
    } else try out.appendSlice(gpa, e.spans);
    gpa.free(e.moved);
    e.moved = try out.toOwnedSlice(gpa);
    e.moved_version = buf.version;
    return e.moved;
}

const Painter = struct {
    gpa: Allocator,
    store: *Store,
    path: []const u8,
    base: ?editor.Highlighter,
};

/// The editor's highlighter of `doc`: tree-sitter's colors with the
/// server's tokens over them; null where it has neither.
pub fn highlighter(fr: *Frame, arena: Allocator, doc: *Document) Allocator.Error!?editor.Highlighter {
    const base = code_colors.highlighter(doc);
    const e = fr.assist.semantic.find(doc.path) orelse return base;
    if (e.version == none) return base;
    const p = try arena.create(Painter);
    p.* = .{ .gpa = fr.assist.gpa, .store = &fr.assist.semantic, .path = doc.path, .base = base };
    return .{ .ctx = p, .spans = spans };
}

fn spans(ctx: *anyopaque, arena: Allocator, buf: *const text.Buffer, range: text.Range) Allocator.Error![]const Span {
    const p: *Painter = @ptrCast(@alignCast(ctx));
    const paint = try arena.alloc(?CodeColor, @intCast(range.len()));
    @memset(paint, null);
    if (p.base) |b| editor.paintOver(paint, range.min, try b.spans(b.ctx, arena, buf, range));
    if (p.store.find(p.path)) |e| editor.paintOver(paint, range.min, try current(p.gpa, e, buf));
    return editor.fromPaint(arena, range.min, paint);
}
