//! Finding and replacing in an editor's buffer: the next match selected,
//! the match the selection holds replaced, every match replaced in one
//! step. ASCII letters' case is ignored, as the RAD Debugger's code view
//! finds.

const std = @import("std");
const text = @import("rstd").text;

const Allocator = std.mem.Allocator;
const Buffer = text.Buffer;
const Replacement = text.Replacement;
const Selection = text.Selection;

/// Selects the match of `needle` after the primary selection, or before
/// it going backward, going round the text's ends; false for none.
pub fn next(gpa: Allocator, buf: *Buffer, needle: []const u8, backward: bool) Allocator.Error!bool {
    const sel = buf.primarySelection().range();
    const from = if (backward) sel.min else sel.max;
    const m = try text.find.wrapped(buf, gpa, needle, from, backward, .{}) orelse return false;
    try buf.setSelections(&.{.{ .mark = m.min, .cursor = m.max }}, 0);
    return true;
}

/// Whether the primary selection holds a match of `needle`.
fn holdsMatch(gpa: Allocator, buf: *const Buffer, needle: []const u8) Allocator.Error!bool {
    const sel = buf.primarySelection().range();
    if (needle.len == 0 or sel.len() != needle.len) return false;
    const s = try buf.slice(gpa, sel);
    defer gpa.free(s);
    return std.ascii.eqlIgnoreCase(s, needle);
}

/// Replaces the match the primary selection holds by `with`, then selects
/// the next match; a selection that holds none only moves to the next.
/// False when there is no match left.
pub fn replaceNext(gpa: Allocator, buf: *Buffer, needle: []const u8, with: []const u8) text.EditError!bool {
    if (try holdsMatch(gpa, buf, needle)) {
        const sel = buf.primarySelection().range();
        try buf.edit(&.{.{ .range = sel, .text = with }}, &.{.at(sel.min + with.len)}, 0, .other);
    }
    return next(gpa, buf, needle, false);
}

/// Replaces every match of `needle` by `with`, as one step; the count.
pub fn replaceAll(gpa: Allocator, buf: *Buffer, needle: []const u8, with: []const u8) text.EditError!usize {
    if (needle.len == 0) return 0;
    // the text read once, where a search per match would read a window each
    const all = try buf.slice(gpa, .{ .min = 0, .max = buf.len() });
    defer gpa.free(all);
    var reps: std.ArrayList(Replacement) = .empty;
    defer reps.deinit(gpa);
    var at: usize = 0;
    while (std.ascii.findIgnoreCasePos(all, at, needle)) |i| : (at = i + needle.len) {
        try reps.append(gpa, .{ .range = .{ .min = i, .max = i + needle.len }, .text = with });
    }
    if (reps.items.len == 0) return 0;
    try buf.edit(reps.items, null, 0, .other);
    return reps.items.len;
}
