//! An editor's folds: runs of lines that belong together, as a grammar
//! says, each shown by a mark beside its first line's number, which closes
//! it to hide the others and opens it again. The reference's views do not
//! fold; this is the editor's own.

const std = @import("std");
const text = @import("rstd").text;

const Allocator = std.mem.Allocator;
const Buffer = text.Buffer;

/// The lines after `row`, up to `last`, belong to it.
pub const Fold = struct { row: u64, last: u64 };

/// Gives the folds of the text, sorted by row, the outer first, one per
/// row, or null until the text is parsed; kept by the giver until the text
/// changes.
pub const Folder = struct {
    ctx: *anyopaque,
    folds: *const fn (ctx: *anyopaque, arena: Allocator, buf: *Buffer) Allocator.Error!?[]const Fold,
};

/// The most folds closed at once; one more is not closed.
pub const max_closed = 256;

/// The folds closed, by their first rows, kept from frame to frame.
pub const Closed = struct {
    rows: [max_closed]u64 = undefined,
    len: usize = 0,
    /// The buffer's version and line count the rows are for.
    version: u64 = 0,
    lines: u64 = 0,

    pub fn items(self: *const Closed) []const u64 {
        return self.rows[0..self.len];
    }

    pub fn has(self: *const Closed, row: u64) bool {
        return std.mem.findScalar(u64, self.items(), row) != null;
    }

    /// Closes the fold of `row`, or opens it.
    pub fn toggle(self: *Closed, row: u64) void {
        if (std.mem.findScalar(u64, self.items(), row)) |i| return self.remove(i);
        if (self.len == max_closed) return;
        self.rows[self.len] = row;
        self.len += 1;
    }

    fn remove(self: *Closed, i: usize) void {
        self.len -= 1;
        self.rows[i] = self.rows[self.len];
    }

    /// Follows the edits since the last frame: with one edit's place known,
    /// its first row `at`, the rows after it move by the lines it added or
    /// took; without it (an undo, several cursors), every fold opens.
    pub fn follow(self: *Closed, buf: *const Buffer, at: ?u64) void {
        const lines = buf.lineCount();
        defer {
            self.version = buf.version;
            self.lines = lines;
        }
        if (self.lines == 0 or buf.version == self.version or lines == self.lines) return;
        const row = at orelse {
            self.len = 0;
            return;
        };
        var i: usize = self.len;
        while (i > 0) {
            i -= 1;
            const r = self.rows[i];
            if (r <= row) continue;
            const moved = @as(i64, @intCast(r)) + @as(i64, @intCast(lines)) - @as(i64, @intCast(self.lines));
            if (moved <= row) self.remove(i) else self.rows[i] = @intCast(moved);
        }
    }

    /// Keeps the rows that begin one of `folds` and whose hidden lines hold
    /// no cursor: a fold a cursor moves into opens.
    pub fn settle(self: *Closed, folds: []const Fold, buf: *const Buffer) void {
        var i: usize = self.len;
        while (i > 0) {
            i -= 1;
            const f = find(folds, self.rows[i]) orelse {
                self.remove(i);
                continue;
            };
            for (buf.selections.items) |s| {
                const line = buf.lineOf(s.cursor);
                if (f.row < line and line <= f.last) {
                    self.remove(i);
                    break;
                }
            }
        }
    }
};

/// The fold of `row` in `folds`.
pub fn find(folds: []const Fold, row: u64) ?Fold {
    var lo: usize = 0;
    var hi: usize = folds.len;
    while (lo < hi) {
        const mid = (lo + hi) / 2;
        if (folds[mid].row < row) lo = mid + 1 else hi = mid;
    }
    if (lo < folds.len and folds[lo].row == row) return folds[lo];
    return null;
}

/// The lines closed folds hide, each run its first and last, sorted, and
/// the rows shown, each a line not hidden.
pub const Hidden = struct {
    runs: []const Fold = &.{},

    /// The runs of the folds of `closed`, in `arena`; a fold inside one
    /// closed is hidden with it.
    pub fn init(arena: Allocator, folds: []const Fold, closed: *const Closed) Allocator.Error!Hidden {
        if (closed.len == 0) return .{};
        var out: std.ArrayList(Fold) = .empty;
        for (folds) |f| {
            if (!closed.has(f.row)) continue;
            if (out.items.len != 0 and f.row <= out.items[out.items.len - 1].last) continue;
            try out.append(arena, .{ .row = f.row + 1, .last = f.last });
        }
        return .{ .runs = out.items };
    }

    /// How many rows `lines` lines show.
    pub fn rows(self: Hidden, lines: u64) u64 {
        var n = lines;
        for (self.runs) |r| n -= r.last - r.row + 1;
        return n;
    }

    /// The line row `row` shows.
    pub fn lineOf(self: Hidden, row: u64) u64 {
        var line = row;
        for (self.runs) |r| {
            if (r.row > line) break;
            line += r.last - r.row + 1;
        }
        return line;
    }

    /// The row that shows `line`, or the row of the fold that hides it.
    pub fn rowOf(self: Hidden, line: u64) u64 {
        var row = line;
        for (self.runs) |r| {
            if (r.row > line) break;
            if (line <= r.last) return row - (line - r.row + 1);
            row -= r.last - r.row + 1;
        }
        return row;
    }
};
