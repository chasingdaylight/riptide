//! An agent's Markdown (#524) as the lines the Agent view shows: the
//! blocks `syntax.markdown` reads, broken to the view's width at their
//! words, each piece in one style, and a fence's code in its language's
//! colors. Each text's lines are made once and kept while it, the width
//! and the fonts' size stay the same.

const std = @import("std");
const editor = @import("../../../ui/__root__.zig").editor;
const markdown = @import("../../../syntax/__root__.zig").markdown;

const Allocator = std.mem.Allocator;
const Block = markdown.Block;
const CodeColor = editor.CodeColor;
pub const Style = markdown.Style;

pub const Piece = struct { text: []const u8, style: Style = .{}, color: ?CodeColor = null };

pub const Line = struct {
    kind: enum { text, code, rule, gap } = .text,
    quotes: u8 = 0,
    lists: u8 = 0,
    marker: []const u8 = "",
    /// A heading's level; 0 for none.
    heading: u8 = 0,
    pieces: []const Piece = &.{},

    /// Its text alone, in `arena`.
    pub fn text(self: Line, arena: Allocator) Allocator.Error![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        for (self.pieces) |p| try out.appendSlice(arena, p.text);
        return out.items;
    }
};

/// How wide text is drawn: by default, no line is broken.
pub const Measure = struct {
    ctx: ?*anyopaque = null,
    /// The width a line has, and that of a quote's or a list's indentation.
    max: f32 = std.math.inf(f32),
    indent: f32 = 0,
    func: *const fn (ctx: ?*anyopaque, text: []const u8, style: Style, heading: u8) Allocator.Error!f32 = none,

    fn none(_: ?*anyopaque, _: []const u8, _: Style, _: u8) Allocator.Error!f32 {
        return 0;
    }
};

/// The colors of a fence's code by the language it names.
pub const Colorer = struct {
    ctx: *anyopaque,
    func: *const fn (ctx: *anyopaque, arena: Allocator, language: []const u8, code: []const u8) Allocator.Error![]const editor.Span,
};

/// The lines of `source`, in `arena`.
pub fn lines(arena: Allocator, source: []const u8, measure: Measure, colorer: ?Colorer) Allocator.Error![]const Line {
    var out: std.ArrayList(Line) = .empty;
    for (try markdown.read(arena, source)) |b| {
        const max = @max(measure.max - measure.indent * @as(f32, @floatFromInt(@as(u16, b.quotes) + b.lists)), measure.max / 4);
        var maker: Maker = .{ .arena = arena, .measure = measure, .max = max, .block = b, .out = &out };
        switch (b.kind) {
            .paragraph, .heading => try maker.words(),
            .code => try maker.code(if (colorer) |c| if (b.language.len != 0) try c.func(c.ctx, arena, b.language, b.text) else &.{} else &.{}),
            .table => try maker.code(&.{}),
            .rule, .gap => try out.append(arena, .{ .kind = if (b.kind == .rule) .rule else .gap, .quotes = b.quotes, .lists = b.lists, .marker = b.marker }),
        }
    }
    return out.items;
}

const Maker = struct {
    arena: Allocator,
    measure: Measure,
    max: f32,
    block: Block,
    out: *std.ArrayList(Line),
    line: std.ArrayList(Piece) = .empty,
    width: f32 = 0,
    first: bool = true,

    fn wide(self: *Maker, p: Piece) Allocator.Error!f32 {
        return self.measure.func(self.measure.ctx, p.text, p.style, self.block.level);
    }

    fn end(self: *Maker) Allocator.Error!void {
        const b = self.block;
        try self.out.append(self.arena, .{
            .kind = if (b.kind == .code or b.kind == .table) .code else .text,
            .quotes = b.quotes,
            .lists = b.lists,
            // on the first line alone
            .marker = if (self.first) b.marker else "",
            .heading = b.level,
            .pieces = self.line.items,
        });
        self.first = false;
        self.line = .empty;
        self.width = 0;
    }

    /// Adds `p`, joined to the piece before it in the same style.
    fn put(self: *Maker, p: Piece, w: f32) Allocator.Error!void {
        self.width += w;
        if (self.line.items.len != 0) {
            const last = &self.line.items[self.line.items.len - 1];
            if (last.style == p.style and last.color == p.color) {
                last.text = try std.mem.concat(self.arena, u8, &.{ last.text, p.text });
                return;
            }
        }
        try self.line.append(self.arena, p);
    }

    /// Adds `p` broken anywhere, where it is wider than what is left.
    fn putBroken(self: *Maker, p: Piece) Allocator.Error!void {
        var rest = p.text;
        while (rest.len != 0) {
            const w = try self.wide(.{ .text = rest, .style = p.style });
            if (self.width + w <= self.max) return self.put(.{ .text = rest, .style = p.style, .color = p.color }, w);
            const n = try self.fitting(rest, p.style);
            const part: Piece = .{ .text = rest[0..n], .style = p.style, .color = p.color };
            if (n != 0) try self.put(part, try self.wide(part));
            rest = rest[n..];
            if (rest.len != 0) try self.end();
        }
    }

    /// How many bytes of `text` fit in what is left of the line, whole
    /// characters; at least one on an empty line.
    fn fitting(self: *Maker, text: []const u8, style: Style) Allocator.Error!usize {
        var lo: usize = 0;
        var hi: usize = text.len;
        while (lo < hi) {
            const mid = (lo + hi + 1) / 2;
            if (self.width + try self.wide(.{ .text = text[0..whole(text, mid)], .style = style }) <= self.max) lo = mid else hi = mid - 1;
        }
        const n = whole(text, lo);
        if (n != 0 or self.line.items.len != 0) return n;
        return @min(text.len, std.unicode.utf8ByteSequenceLength(text[0]) catch 1);
    }

    /// The block's spans, broken between words.
    fn words(self: *Maker) Allocator.Error!void {
        // a word may go on from one style to the next, so it is kept until
        // a space ends it
        var word: std.ArrayList(Piece) = .empty;
        var space: ?Piece = null;
        for (self.block.spans) |s| {
            if (std.mem.eql(u8, s.text, "\n")) {
                try self.putWord(&word, &space);
                space = null;
                try self.end();
                continue;
            }
            var at: usize = 0;
            while (at < s.text.len) {
                const from = at;
                if (s.text[at] == ' ') {
                    while (at < s.text.len and s.text[at] == ' ') at += 1;
                    try self.putWord(&word, &space);
                    space = .{ .text = s.text[from..at], .style = s.style };
                    continue;
                }
                while (at < s.text.len and s.text[at] != ' ') at += 1;
                try word.append(self.arena, .{ .text = s.text[from..at], .style = s.style });
            }
        }
        try self.putWord(&word, &space);
        if (self.line.items.len != 0 or self.first) try self.end();
    }

    fn putWord(self: *Maker, word: *std.ArrayList(Piece), space: *?Piece) Allocator.Error!void {
        if (word.items.len == 0) return;
        var w: f32 = 0;
        for (word.items) |p| w += try self.wide(p);
        if (self.line.items.len != 0) {
            const gap = if (space.*) |p| try self.wide(p) else 0;
            if (self.width + gap + w > self.max) try self.end() else if (space.*) |p| try self.put(p, gap);
        }
        space.* = null;
        for (word.items) |p| if (w > self.max) try self.putBroken(p) else try self.put(p, try self.wide(p));
        word.clearRetainingCapacity();
    }

    /// The block's text, a line each, in the code font.
    fn code(self: *Maker, spans: []const editor.Span) Allocator.Error!void {
        const text = self.block.text;
        const style: Style = .{ .code = true };
        var min: usize = 0;
        while (true) {
            const max = std.mem.findScalarPos(u8, text, min, '\n') orelse text.len;
            var at = min;
            for (spans) |s| {
                const lo: usize = @intCast(s.range.min);
                const hi: usize = @intCast(s.range.max);
                if (hi <= at or lo >= max) continue;
                if (lo > at) try self.putBroken(.{ .text = try noTabs(self.arena, text[at..lo]), .style = style });
                try self.putBroken(.{ .text = try noTabs(self.arena, text[@max(lo, at)..@min(hi, max)]), .style = style, .color = s.color });
                at = @min(hi, max);
            }
            if (at < max) try self.putBroken(.{ .text = try noTabs(self.arena, text[at..max]), .style = style });
            try self.end();
            if (max == text.len) return;
            min = max + 1;
        }
    }
};

fn noTabs(arena: Allocator, text: []const u8) Allocator.Error![]const u8 {
    return std.mem.replaceOwned(u8, arena, std.mem.trimEnd(u8, text, "\r"), "\t", "    ");
}

/// `n` moved back to the start of a character of `text`.
fn whole(text: []const u8, n: usize) usize {
    var i = n;
    while (i > 0 and i < text.len and text[i] & 0xc0 == 0x80) i -= 1;
    return i;
}

/// The lines kept, by a key of the view's for each text.
pub const Cache = struct {
    const Entry = struct { arena: std.heap.ArenaAllocator, made_of: u64, lines: []const Line };

    gpa: Allocator,
    map: std.AutoHashMapUnmanaged(u64, Entry) = .empty,

    pub fn init(gpa: Allocator) Cache {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *Cache) void {
        var it = self.map.valueIterator();
        while (it.next()) |e| e.arena.deinit();
        self.map.deinit(self.gpa);
    }

    /// The lines of `source`, the text `key`, valid until the next call for
    /// that text; `look` stands for the fonts they are measured with.
    pub fn get(self: *Cache, key: u64, source: []const u8, look: u64, measure: Measure, colorer: ?Colorer) Allocator.Error![]const Line {
        var h: std.hash.Wyhash = .init(look);
        h.update(std.mem.asBytes(&measure.max));
        h.update(source);
        const made_of = h.final();
        const e = try self.map.getOrPut(self.gpa, key);
        if (e.found_existing) {
            if (e.value_ptr.made_of == made_of) return e.value_ptr.lines;
            _ = e.value_ptr.arena.reset(.retain_capacity);
        } else e.value_ptr.* = .{ .arena = .init(self.gpa), .made_of = 0, .lines = &.{} };
        // nothing kept should this fail
        e.value_ptr.made_of = ~made_of;
        e.value_ptr.lines = &.{};
        const arena = e.value_ptr.arena.allocator();
        e.value_ptr.lines = try lines(arena, try arena.dupe(u8, source), measure, colorer);
        e.value_ptr.made_of = made_of;
        return e.value_ptr.lines;
    }
};

test {
    _ = @import("_test/markdown.zig");
}
