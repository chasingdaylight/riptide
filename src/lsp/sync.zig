//! A document's change since the server last had it, as one replacement:
//! the text between the common start and the common end of the old and the
//! new text, which is what was changed however many edits made it, with
//! its range in the old text's lines and UTF-16 characters.

const std = @import("std");
const lsp = @import("rstd").lsp;

const ContentChange = lsp.types.ContentChange;

/// What `old` and `new` have the same: the bytes at the start and at the
/// end, not within a character or a line break; null when they are the
/// same throughout.
pub fn same(old: []const u8, new: []const u8) ?struct { start: usize, tail: usize } {
    if (std.mem.eql(u8, old, new)) return null;
    var start: usize = 0;
    const most = @min(old.len, new.len);
    while (start < most and old[start] == new[start]) start += 1;
    // not within a character, which the server counts whole
    while (start > 0 and isContinuation(old, start)) start -= 1;
    // nor within a line break, which the server counts as one
    if (start > 0 and isInBreak(old, start)) start -= 1;
    var tail: usize = 0;
    while (tail < most - start and old[old.len - 1 - tail] == new[new.len - 1 - tail]) tail += 1;
    while (tail > 0 and isContinuation(old, old.len - tail)) tail -= 1;
    if (tail > 0 and isInBreak(old, old.len - tail)) tail -= 1;
    return .{ .start = start, .tail = tail };
}

/// The change that makes `old` into `new`; null when they are the same.
/// Its text is a slice of `new`.
pub fn change(old: []const u8, new: []const u8) ?ContentChange {
    const s = same(old, new) orelse return null;
    return .{
        .range = .{ .start = lsp.types.positionOf(old, s.start), .end = lsp.types.positionOf(old, old.len - s.tail) },
        .text = new[s.start .. new.len - s.tail],
    };
}

fn isContinuation(text: []const u8, i: usize) bool {
    return i < text.len and text[i] & 0xc0 == 0x80;
}

fn isInBreak(text: []const u8, i: usize) bool {
    return i > 0 and i < text.len and text[i - 1] == '\r' and text[i] == '\n';
}

test {
    _ = @import("_test/sync.zig");
}
