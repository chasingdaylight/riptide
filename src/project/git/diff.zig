//! A file's diff as git writes it (`git diff`), read into lines with their
//! kind and their numbers on each side (#343). A combined diff, which git
//! writes for a conflicted file, has a column of marks per parent; a line
//! is added or removed where any of them says so.

const std = @import("std");
const status = @import("status.zig");

const Allocator = std.mem.Allocator;

pub const Kind = enum {
    /// `diff --git`, `index`, `---`, `+++` and the like.
    header,
    /// `@@ -1,2 +1,3 @@`, with the function git names after it.
    hunk,
    context,
    added,
    removed,
    /// `\ No newline at end of file`.
    note,
};

pub const Line = struct {
    kind: Kind,
    /// Without its marks.
    text: []const u8,
    /// As git wrote it, marks and carriage return included, for a patch.
    raw: []const u8 = "",
    /// From 1; null where the line is not on that side.
    old: ?u32 = null,
    new: ?u32 = null,
    /// The line of the new side to go to for it: its own, or for a removed
    /// line the one after it; 0 outside the hunks.
    at: u32 = 0,
};

/// The arguments after `git` for the diff of `f`, in `arena`: the working
/// tree's against the index for a changed or conflicted file, the index's
/// against the head for a staged one, and an untracked file against
/// nothing (`--no-index`, which exits with 1 where they differ).
pub fn args(arena: Allocator, f: status.File) Allocator.Error![]const []const u8 {
    const base = [_][]const u8{ "diff", "--no-color", "--no-ext-diff", "--no-renames" };
    return switch (f.group) {
        .changed, .conflicted => std.mem.concat(arena, []const u8, &.{ &base, &.{ "--", f.path } }),
        .staged => if (f.from.len != 0)
            std.mem.concat(arena, []const u8, &.{ &base, &.{ "--cached", "-M", "--", f.from, f.path } })
        else
            std.mem.concat(arena, []const u8, &.{ &base, &.{ "--cached", "--", f.path } }),
        .untracked => std.mem.concat(arena, []const u8, &.{ &base, &.{ "--no-index", "--", "/dev/null", f.path } }),
    };
}

/// Reads `out` into lines in `arena`; their text points into `out`.
pub fn parse(arena: Allocator, out: []const u8) Allocator.Error![]const Line {
    var lines: std.ArrayList(Line) = .empty;
    var it = std.mem.splitScalar(u8, out, '\n');
    // the marks before a line of a hunk: one per parent
    var marks: usize = 0;
    var old: u32 = 0;
    var new: u32 = 0;
    while (it.next()) |raw| {
        const line = std.mem.trimEnd(u8, raw, "\r");
        // the line appended below keeps its raw text
        const start = lines.items.len;
        defer for (lines.items[start..]) |*l| {
            l.raw = raw;
        };
        if (line.len == 0 and it.peek() == null) break;
        if (std.mem.startsWith(u8, line, "@@")) {
            const ats = std.mem.findNone(u8, line, "@") orelse line.len;
            marks = ats - 1;
            const r = ranges(line[ats..]);
            old = r.old;
            new = r.new;
            try lines.append(arena, .{ .kind = .hunk, .text = line, .at = new });
            continue;
        }
        if (marks == 0 or std.mem.startsWith(u8, line, "diff ")) {
            marks = 0;
            try lines.append(arena, .{ .kind = .header, .text = line });
            continue;
        }
        if (line.len != 0 and line[0] == '\\') {
            try lines.append(arena, .{ .kind = .note, .text = line });
            continue;
        }
        const m = line[0..@min(marks, line.len)];
        const text = line[m.len..];
        if (std.mem.findScalar(u8, m, '-') != null) {
            try lines.append(arena, .{ .kind = .removed, .text = text, .old = old, .at = new });
            old += 1;
        } else if (std.mem.findScalar(u8, m, '+') != null) {
            try lines.append(arena, .{ .kind = .added, .text = text, .new = new, .at = new });
            new += 1;
        } else {
            try lines.append(arena, .{ .kind = .context, .text = text, .old = old, .new = new, .at = new });
            old += 1;
            new += 1;
        }
    }
    return lines.items;
}

/// The first lines of a hunk's header, after its `@`s: the first range's
/// start (the old side, or the first parent's) and the last's (the new).
fn ranges(rest: []const u8) struct { old: u32, new: u32 } {
    var old: u32 = 1;
    var new: u32 = 1;
    var it = std.mem.tokenizeScalar(u8, rest, ' ');
    var first = true;
    while (it.next()) |t| {
        if (t.len < 2 or (t[0] != '-' and t[0] != '+')) break;
        const end = std.mem.findScalar(u8, t, ',') orelse t.len;
        const n = std.fmt.parseInt(u32, t[1..end], 10) catch break;
        if (t[0] == '-' and first) old = n;
        if (t[0] == '+') new = n;
        first = false;
    }
    return .{ .old = old, .new = new };
}
