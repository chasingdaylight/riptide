//! Notes on lines, such as the problems a compiler or a language server
//! reports: each line with notes has its number in the color of the most
//! severe, a tint of that color, and the notes' messages after its text.

const std = @import("std");
const draw = @import("rstd").rgl.drawlist;
const core = @import("../core/__root__.zig");

const Allocator = std.mem.Allocator;

pub const Severity = enum {
    @"error",
    warning,
    note,

    /// The theme's tag whose text color shows it.
    pub fn tag(self: Severity) []const u8 {
        return switch (self) {
            .@"error" => "bad",
            .warning => "neutral",
            .note => "weak",
        };
    }
};

pub const Note = struct {
    /// 0-based.
    line: u64,
    severity: Severity,
    message: []const u8,
    /// The bytes of its line it is about, from the line's start, which are
    /// underlined: the word at `start` where `end` is not after it; none
    /// without a `start`.
    start: ?u64 = null,
    end: ?u64 = null,
};

/// A part of a line underlined, in bytes from the line's start.
pub const Underline = struct { min: u64, max: u64, severity: Severity };

/// The underlines of `line`'s notes, whose text is `text`, in `arena`.
pub fn underlines(arena: Allocator, notes: []const Note, line: u64, text: []const u8) Allocator.Error![]const Underline {
    var out: std.ArrayList(Underline) = .empty;
    for (notes) |n| {
        if (n.line != line) continue;
        const r = span(n, text) orelse continue;
        try out.append(arena, .{ .min = r.min, .max = r.max, .severity = n.severity });
    }
    return out.items;
}

/// The parts of `all` between the line's bytes `from` and `to`, counted
/// from `from`: a wrapped row's underlines.
pub fn clip(arena: Allocator, all: []const Underline, from: u64, to: u64) Allocator.Error![]const Underline {
    var out: std.ArrayList(Underline) = .empty;
    for (all) |u| {
        const lo = @max(u.min, from);
        const hi = @min(u.max, to);
        if (lo < hi) try out.append(arena, .{ .min = lo - from, .max = hi - from, .severity = u.severity });
    }
    return out.items;
}

/// The bytes of its line note `n` is about, in a line of text `text`: at
/// least one character, or the word at its start.
pub fn span(n: Note, text: []const u8) ?struct { min: u64, max: u64 } {
    const start = @min(n.start orelse return null, text.len);
    var end = @min(n.end orelse start, text.len);
    if (end <= start) {
        end = start;
        while (end < text.len and isWord(text[end])) end += 1;
        if (end == start) end = @min(start + 1, text.len);
    }
    // the end of a line underlines its last character
    if (end == start and start > 0) return .{ .min = start - 1, .max = start };
    return .{ .min = start, .max = end };
}

fn isWord(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_' or c >= 0x80;
}

/// The notes of `line` whose bytes hold column `column` of the line, whose
/// text is `text`, in `arena`.
pub fn at(arena: Allocator, notes: []const Note, line: u64, column: u64, text: []const u8) Allocator.Error![]const Note {
    var out: std.ArrayList(Note) = .empty;
    for (notes) |n| {
        if (n.line != line) continue;
        const r = span(n, text) orelse continue;
        if (r.min <= column and column < @max(r.max, r.min + 1)) try out.append(arena, n);
    }
    return out.items;
}

/// The text colors of the severities, from the theme on `ui`'s stacks.
pub fn colors(ui: *core.State) Allocator.Error![3]core.RGBAf32 {
    var out: [3]core.RGBAf32 = undefined;
    for (&out, 0..) |*c, i| {
        _ = try ui.pushTag(@as(Severity, @fromBackingInt(@intCast(i))).tag());
        defer _ = ui.popTag();
        c.* = try ui.colorFromName("text");
    }
    return out;
}

/// The most severe of the notes of `line`, if it has any.
pub fn worst(notes: []const Note, line: u64) ?Severity {
    var out: ?Severity = null;
    for (notes) |n| {
        if (n.line != line) continue;
        if (out == null or @backingInt(n.severity) < @backingInt(out orelse n.severity)) out = n.severity;
    }
    return out;
}

/// Appends the messages of `line`'s notes to `fs`, each in its color,
/// after a gap of four spaces.
pub fn appendMessages(arena: Allocator, fs: *draw.FStrList, params: draw.FStrParams, palette: *const [3]core.RGBAf32, notes: []const Note, line: u64) Allocator.Error!void {
    for (notes) |n| {
        if (n.line != line) continue;
        try fs.pushNew(arena, params, .{}, "    ");
        // one line of it
        const first = n.message[0 .. std.mem.findScalar(u8, n.message, '\n') orelse n.message.len];
        try fs.pushNew(arena, params, .{ .color = palette[@backingInt(n.severity)] }, first);
    }
}
