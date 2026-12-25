//! What colors an editor's text: spans of the text, each with one of the
//! theme's code colors, given for the lines in view by whoever knows the
//! language. The colors are the reference's code color slots
//! (`RD_CodeColorSlot`, `src/raddbg/raddbg_core.h`, commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools).

const std = @import("std");
const text = @import("rstd").text;
const draw = @import("rstd").rgl.drawlist;
const core = @import("../core/__root__.zig");

const Allocator = std.mem.Allocator;
const Range = text.Range;

/// A code color slot; each is the theme's color named `code_` and the tag.
pub const CodeColor = enum {
    default,
    symbol,
    type,
    local,
    register,
    keyword,
    delimiter_or_operator,
    numeric,
    string,
    meta,
    comment,

    pub const count = @typeInfo(CodeColor).@"enum".field_names.len;

    /// The theme's name for the color.
    pub fn name(self: CodeColor) []const u8 {
        return switch (self) {
            inline else => |c| "code_" ++ @tagName(c),
        };
    }
};

/// Bytes of the text in one color.
pub const Span = struct { range: Range, color: CodeColor };

/// Gives the spans of `range` of the text, sorted and not overlapping, in
/// `arena`; text no span covers has the default color.
pub const Highlighter = struct {
    ctx: *anyopaque,
    spans: *const fn (ctx: *anyopaque, arena: Allocator, buf: *const text.Buffer, range: Range) Allocator.Error![]const Span,
};

/// Gives the indentation of a new line begun at `at`, one level being
/// `unit`, in `arena`; null to keep the line's own.
pub const Indenter = struct {
    ctx: *anyopaque,
    indent: *const fn (ctx: *anyopaque, arena: Allocator, buf: *const text.Buffer, at: u64, unit: []const u8) Allocator.Error!?[]const u8,
};

/// The colors of the slots, from the theme on `ui`'s stacks.
pub fn palette(ui: *core.State) Allocator.Error![CodeColor.count]core.RGBAf32 {
    var out: [CodeColor.count]core.RGBAf32 = undefined;
    for (&out, 0..) |*c, i| c.* = try ui.colorFromName(@as(CodeColor, @fromBackingInt(@intCast(i))).name());
    return out;
}

/// The pieces of line `line` (the bytes `range` of the text) in their
/// colors, from `spans`, sorted, in `arena`.
pub fn lineFstrs(arena: Allocator, params: draw.FStrParams, colors: *const [CodeColor.count]core.RGBAf32, line: []const u8, range: Range, spans: []const Span) Allocator.Error!draw.FStrList {
    var out: draw.FStrList = .empty;
    var at: u64 = range.min;
    // the first span that ends in the line
    var lo: usize = 0;
    var hi: usize = spans.len;
    while (lo < hi) {
        const mid = (lo + hi) / 2;
        if (spans[mid].range.max <= range.min) lo = mid + 1 else hi = mid;
    }
    for (spans[lo..]) |s| {
        if (s.range.min >= range.max) break;
        const min = @max(s.range.min, at);
        const max = @min(s.range.max, range.max);
        if (max <= min) continue;
        if (min > at) try out.pushNew(arena, params, .{}, line[@intCast(at - range.min)..@intCast(min - range.min)]);
        try out.pushNew(arena, params, .{ .color = colors[@backingInt(s.color)] }, line[@intCast(min - range.min)..@intCast(max - range.min)]);
        at = max;
    }
    if (at < range.max or out.items.items.len == 0) try out.pushNew(arena, params, .{}, line[@intCast(at - range.min)..]);
    return out;
}

/// The spans of `paint`, each byte's color from `min` on, in `arena`.
pub fn fromPaint(arena: Allocator, min: u64, paint: []const ?CodeColor) Allocator.Error![]const Span {
    var out: std.ArrayList(Span) = .empty;
    var i: usize = 0;
    while (i < paint.len) {
        const color = paint[i];
        var j = i + 1;
        while (j < paint.len and paint[j] == color) j += 1;
        if (color) |c| try out.append(arena, .{ .range = .{ .min = min + i, .max = min + j }, .color = c });
        i = j;
    }
    return out.items;
}

/// Paints `spans` over `paint`, the colors of the bytes from `min` on.
pub fn paintOver(paint: []?CodeColor, min: u64, spans: []const Span) void {
    const max = min + paint.len;
    for (spans) |s| {
        if (s.range.max <= min or s.range.min >= max) continue;
        const lo: usize = @intCast(@max(s.range.min, min) - min);
        const hi: usize = @intCast(@min(s.range.max, max) - min);
        @memset(paint[lo..hi], s.color);
    }
}
