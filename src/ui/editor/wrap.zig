//! The rows an editor shows: each line in view as one row, or as the rows
//! it wraps to at the view's width (rstd's `text.wrap`), the line numbers
//! and folds staying with the lines. The view scrolls by lines, so only
//! the lines in view and near the cursor are wrapped, never the whole
//! text. The reference's code view does not wrap; this is the editor's own.

const std = @import("std");
const text = @import("rstd").text;
const folds_mod = @import("folds.zig");

const Allocator = std.mem.Allocator;
const Buffer = text.Buffer;
const Range = text.Range;

/// The rows in view, each its text, its bytes, the line it shows, and
/// which of that line's rows it is.
pub const Layout = struct {
    texts: []const []const u8,
    ranges: []const Range,
    lines: []const u64,
    parts: []const u32,

    /// Whether row `i`'s line goes on in the next row.
    pub fn continues(self: Layout, i: usize) bool {
        return i + 1 < self.parts.len and self.parts[i + 1] != 0;
    }

    /// The row that shows `offset`: where a line wraps, the offset shows
    /// at the start of the next row; null when no row does.
    pub fn rowOf(self: Layout, offset: u64) ?usize {
        for (self.ranges, 0..) |r, i| {
            if (offset < r.min or offset > r.max) continue;
            if (offset == r.max and self.continues(i)) continue;
            return i;
        }
        return null;
    }
};

/// The rows in view from the hidden row `first`: the rows to `last`, one
/// each, when `columns` is 0; else those rows wrapped to `columns`, until
/// there are `want` rows or the text ends at `total`.
pub fn layout(arena: Allocator, buf: *const Buffer, hidden: folds_mod.Hidden, first: i64, last: i64, total: i64, want: usize, columns: u64, tab_width: u64) Allocator.Error!Layout {
    var texts: std.ArrayList([]const u8) = .empty;
    var ranges: std.ArrayList(Range) = .empty;
    var lines: std.ArrayList(u64) = .empty;
    var parts: std.ArrayList(u32) = .empty;
    var row = first;
    while (row < total and (if (columns == 0) row <= last else ranges.items.len < want)) : (row += 1) {
        const line = hidden.lineOf(@intCast(row));
        const r = buf.lineRange(line);
        const t = try buf.slice(arena, r);
        for (try rowsIn(arena, t, r.min, columns, tab_width), 0..) |part, i| {
            try texts.append(arena, t[part.min - r.min .. part.max - r.min]);
            try ranges.append(arena, part);
            try lines.append(arena, line);
            try parts.append(arena, @intCast(i));
        }
    }
    return .{ .texts = texts.items, .ranges = ranges.items, .lines = lines.items, .parts = parts.items };
}

/// The bytes of each row that line `line` wraps to.
pub fn lineRows(arena: Allocator, buf: *const Buffer, line: u64, columns: u64, tab_width: u64) Allocator.Error![]const Range {
    const r = buf.lineRange(line);
    return rowsIn(arena, try buf.slice(arena, r), r.min, columns, tab_width);
}

/// The rows of the line `t`, which begins at offset `base`.
fn rowsIn(arena: Allocator, t: []const u8, base: u64, columns: u64, tab_width: u64) Allocator.Error![]const Range {
    var out: std.ArrayList(Range) = .empty;
    var it: text.wrap.Rows = .{ .line = t, .columns = columns, .tab_width = tab_width };
    var start: usize = 0;
    while (true) {
        const end = it.next() orelse t.len;
        try out.append(arena, .{ .min = base + start, .max = base + end });
        if (end == t.len) return out.items;
        start = end;
    }
}

/// Which of `rows` shows `offset`: where a line wraps, the start of the
/// next row.
pub fn rowIn(rows: []const Range, offset: u64) usize {
    for (rows, 0..) |r, i| if (offset < r.max) return i;
    return rows.len - 1;
}

/// How many rows the hidden row `row` wraps to.
fn rowsOf(arena: Allocator, buf: *const Buffer, hidden: folds_mod.Hidden, row: i64, columns: u64, tab_width: u64) Allocator.Error!u64 {
    const t = try buf.slice(arena, buf.lineRange(hidden.lineOf(@intCast(row))));
    return text.wrap.rowCount(t, columns, tab_width);
}

/// The first hidden row to show for the cursor's row, `cursor_row`, and
/// `margin` rows below it to be in a view of `view_rows` rows: `top` when
/// they are, else the lowest that shows them.
pub fn topToShow(arena: Allocator, buf: *const Buffer, hidden: folds_mod.Hidden, top: i64, cursor_row: i64, view_rows: i64, margin: i64, columns: u64, tab_width: u64) Allocator.Error!i64 {
    if (cursor_row < top) return top;
    // every row is one or more rows, so one too far for the view needs no count
    if (cursor_row - top < view_rows) {
        var used = margin;
        var r = top;
        while (r <= cursor_row) : (r += 1) used += @intCast(try rowsOf(arena, buf, hidden, r, columns, tab_width));
        if (used <= view_rows) return top;
    }
    var used = margin;
    var r = cursor_row;
    while (r >= 0) : (r -= 1) {
        used += @intCast(try rowsOf(arena, buf, hidden, r, columns, tab_width));
        if (used > view_rows) return @min(r + 1, cursor_row);
    }
    return 0;
}
