//! One hunk of a file's diff (`diff.parse`) as a patch of its own, for
//! `git apply` to stage, unstage or discard (#384): the diff's header, then
//! the hunk's lines, each as git wrote it.

const std = @import("std");
const diff = @import("diff.zig");

const Allocator = std.mem.Allocator;

/// The index of the header of the hunk that line `at` is in; null outside
/// the hunks.
pub fn of(lines: []const diff.Line, at: usize) ?usize {
    var i = @min(at + 1, lines.len);
    while (i > 0) {
        i -= 1;
        switch (lines[i].kind) {
            .hunk => return i,
            .header => return null,
            else => {},
        }
    }
    return null;
}

/// The patch of the hunk whose header is `lines[h]`, in `arena`: the
/// header lines before the first hunk, then the hunk's lines.
pub fn patch(arena: Allocator, lines: []const diff.Line, h: usize) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (lines) |l| {
        if (l.kind != .header) break;
        try line(arena, &out, l);
    }
    for (lines[h..], h..) |l, i| {
        if (i != h and (l.kind == .hunk or l.kind == .header)) break;
        try line(arena, &out, l);
    }
    return out.items;
}

fn line(arena: Allocator, out: *std.ArrayList(u8), l: diff.Line) Allocator.Error!void {
    try out.appendSlice(arena, l.raw);
    try out.append(arena, '\n');
}
