//! Which of the unusual characters `rstd.text.unusual` finds in a line an
//! editor marks: all outside ASCII, or in comments and strings only what
//! hides or misleads, or only what cannot be seen or looks like ASCII.

const std = @import("std");
const text = @import("rstd").text;

const Allocator = std.mem.Allocator;
const Mark = text.unusual.Mark;
const Range = text.Range;

pub const Marking = enum {
    /// Every character outside plain ASCII.
    all,
    /// As `all` in code; in comments, strings and prose, only invisible
    /// characters, spaces that are not a space and bytes that are not UTF-8.
    relaxed,
    /// Those everywhere, and the characters that look like ASCII ones.
    misleading,
};

/// Gives the parts of `range` that are comments, strings or prose, sorted
/// and not overlapping, in `arena`.
pub const Prose = struct {
    ctx: *anyopaque,
    ranges: *const fn (ctx: *anyopaque, arena: Allocator, buf: *const text.Buffer, range: Range) Allocator.Error![]const Range,
};

/// The marks of `line`, the bytes from `min` of the text, in `arena`;
/// `prose` is the text's comments, strings and prose, for `relaxed`.
pub fn marks(arena: Allocator, marking: Marking, line: []const u8, min: u64, prose: []const Range) Allocator.Error![]const Mark {
    var found: std.ArrayList(Mark) = .empty;
    try text.unusual.find(arena, line, &found);
    switch (marking) {
        .all => {},
        .misleading => text.unusual.keepMisleading(line, &found),
        .relaxed => {
            var kept: usize = 0;
            var at: usize = 0;
            for (found.items) |m| {
                while (at < prose.len and prose[at].max <= min + m.min) at += 1;
                if (m.kind == .other and at < prose.len and prose[at].min <= min + m.min) continue;
                found.items[kept] = m;
                kept += 1;
            }
            found.shrinkRetainingCapacity(kept);
        },
    }
    return found.items;
}
