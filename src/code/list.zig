//! Rewriting a list in braces (the enumeration's names, the table's rows)
//! with its items in a new order, some gone and some new. An item keeps its
//! own text and the edits made inside it.
//!
//! A list whose items each begin a line of their own is edited by lines: an
//! item takes with it everything from the end of the line of the item before
//! it to the end of its own line, so the comments above it and on its line
//! move and go with it. Any other list is edited between its first item and
//! its last, joining the items as its first two are joined; it cannot be
//! when a comment stands between two items, which is `error.CommentInTheWay`.

const std = @import("std");

const Layout = @import("Layout.zig");
const edit = @import("edit.zig");
const read = @import("read.zig");

const Edit = edit.Edit;
const Writer = std.Io.Writer;

/// An item of the new list: one of the old ones, new text, or whole lines
/// with their comma, for a list edited by lines (`byLines`)
pub const Item = union(enum) { old: usize, new: []const u8, lines: []const u8 };

pub const Error = error{ CommentInTheWay, OutOfMemory };

/// What the language indents a level by
pub const indent_unit = "    ";

/// The edit that makes `list` hold `order`. `inner` are the edits inside its
/// items, sorted; they are applied within the returned edit, which replaces
/// them all. Panics on `.lines` in a list not edited by lines, a bug of the caller.
pub fn relist(arena: std.mem.Allocator, text: []const u8, list: Layout.List, order: []const Item, inner: []const Edit) Error!Edit {
    var out: Writer.Allocating = .init(arena);
    const w = &out.writer;
    const items = list.items;
    if (order.len == 0) return .{ .start = list.open, .end = list.close, .text = "" };
    if (items.len == 0) {
        // an empty list becomes one of lines
        if (std.mem.trim(u8, text[list.open..list.close], " \t\r\n").len != 0) return error.CommentInTheWay;
        const base = indentAt(text, list.open);
        w.writeByte('\n') catch return error.OutOfMemory;
        for (order) |item| (switch (item) {
            .new => |t| w.print("{s}{s}{s},\n", .{ base, indent_unit, t }),
            .lines => |t| w.writeAll(t),
            // an empty list has none
            .old => unreachable,
        }) catch return error.OutOfMemory;
        w.writeAll(base) catch return error.OutOfMemory;
        return .{ .start = list.open, .end = list.close, .text = out.written() };
    }
    if (try lineBounds(arena, text, list)) |bounds| {
        const first_line = read.lineStart(text, items[0].start);
        const indent = text[first_line..items[0].start];
        for (order, 0..) |item, k| switch (item) {
            .old => |i| {
                const last = k + 1 == order.len;
                if (!last and !commaAfter(text, items[i].end)) {
                    // the item comes before others now: it needs a comma
                    try renderWith(arena, w, text, bounds[i], bounds[i + 1], inner, .{ .start = items[i].end, .end = items[i].end, .text = "," });
                } else edit.render(w, text, bounds[i], bounds[i + 1], inner) catch return error.OutOfMemory;
            },
            .new => |t| w.print("{s}{s},\n", .{ indent, t }) catch return error.OutOfMemory,
            .lines => |t| w.writeAll(t) catch return error.OutOfMemory,
        };
        return .{ .start = bounds[0], .end = bounds[items.len], .text = out.written() };
    }
    // one line, or items sharing lines
    for (items[0 .. items.len - 1], items[1..]) |a, b| {
        if (hasComment(text[a.end..b.start])) return error.CommentInTheWay;
    }
    const sep = if (items.len >= 2) text[items[0].end..items[1].start] else ", ";
    for (order, 0..) |item, k| {
        if (k != 0) w.writeAll(sep) catch return error.OutOfMemory;
        switch (item) {
            .old => |i| edit.render(w, text, items[i].start, items[i].end, inner) catch return error.OutOfMemory,
            .new => |t| w.writeAll(t) catch return error.OutOfMemory,
            // the caller asked `byLines` first
            .lines => unreachable,
        }
    }
    return .{ .start = items[0].start, .end = items[items.len - 1].end, .text = out.written() };
}

/// Whether `relist` edits the list by lines: its items each begin a line,
/// or it is empty
pub fn byLines(arena: std.mem.Allocator, text: []const u8, list: Layout.List) error{OutOfMemory}!bool {
    return list.items.len == 0 or try lineBounds(arena, text, list) != null;
}

/// What `relist` indents a new item's line by: as the first item's, or a
/// level more than the brace's line for an empty list
pub fn itemIndent(arena: std.mem.Allocator, text: []const u8, list: Layout.List) error{OutOfMemory}![]const u8 {
    if (list.items.len == 0) return std.mem.concat(arena, u8, &.{ indentAt(text, list.open), indent_unit });
    return indentAt(text, list.items[0].start);
}

/// The lines item `i` takes with it when the list is edited by lines: the
/// comments above it and on its line; null when it is not
pub fn lineSpan(arena: std.mem.Allocator, text: []const u8, list: Layout.List, i: usize) error{OutOfMemory}!?Layout.Span {
    const bounds = try lineBounds(arena, text, list) orelse return null;
    return .{ .start = bounds[i], .end = bounds[i + 1] };
}

/// `text` with the lines that begin with `from` beginning with `to`
/// instead; the first line too when `first`
pub fn reindent(arena: std.mem.Allocator, text: []const u8, from: []const u8, to: []const u8, first: bool) error{OutOfMemory}![]const u8 {
    var out: Writer.Allocating = .init(arena);
    var lines = std.mem.splitScalar(u8, text, '\n');
    var k: usize = 0;
    while (lines.next()) |line| : (k += 1) {
        if (k != 0) out.writer.writeByte('\n') catch return error.OutOfMemory;
        const shifted = (k != 0 or first) and std.mem.startsWith(u8, line, from) and line.len != 0;
        (if (shifted) out.writer.print("{s}{s}", .{ to, line[from.len..] }) else out.writer.writeAll(line)) catch return error.OutOfMemory;
    }
    return out.written();
}

/// Renders the span with the inner edits and one more
fn renderWith(arena: std.mem.Allocator, w: *Writer, text: []const u8, start: u32, end: u32, inner: []const Edit, extra: Edit) Error!void {
    const all = try arena.alloc(Edit, inner.len + 1);
    @memcpy(all[0..inner.len], inner);
    all[inner.len] = extra;
    edit.sort(all);
    edit.render(w, text, start, end, all) catch return error.OutOfMemory;
}

/// Where each item's lines begin, and where the last's end; null when the
/// items do not each begin a line of their own
fn lineBounds(arena: std.mem.Allocator, text: []const u8, list: Layout.List) error{OutOfMemory}!?[]u32 {
    const items = list.items;
    const bounds = try arena.alloc(u32, items.len + 1);
    // the rest of the brace's line holds nothing but a comment
    const first_break = std.mem.findScalarPos(u8, text, list.open, '\n') orelse return null;
    if (first_break >= items[0].start) return null;
    const rest = std.mem.trim(u8, text[list.open..first_break], " \t\r");
    if (rest.len != 0 and !std.mem.startsWith(u8, rest, "//")) return null;
    bounds[0] = @intCast(first_break + 1);
    for (items, 0..) |item, i| {
        const end = read.lineEnd(text, item.end);
        const next = if (i + 1 < items.len) items[i + 1].start else list.close;
        if (next < end) return null;
        bounds[i + 1] = end;
    }
    return bounds;
}

/// Whether a comma follows `at`, past spaces
pub fn commaAfter(text: []const u8, at: u32) bool {
    var i: usize = at;
    while (i < text.len and (text[i] == ' ' or text[i] == '\t')) i += 1;
    return i < text.len and text[i] == ',';
}

/// Whether a comment begins in `between`
pub fn hasComment(between: []const u8) bool {
    return std.mem.find(u8, between, "//") != null or std.mem.find(u8, between, "/*") != null;
}

/// The spaces that begin the line `at` is on
pub fn indentAt(text: []const u8, at: usize) []const u8 {
    const start = read.lineStart(text, at);
    var end: usize = start;
    while (end < text.len and (text[end] == ' ' or text[end] == '\t')) end += 1;
    return text[start..end];
}
