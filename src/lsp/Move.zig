//! How a change of a document moves the places after it, so that what a
//! server said of the text before the change stays on its text.

const std = @import("std");
const types = @import("rstd").lsp.types;

const Move = @This();

/// What was replaced, in the text before.
start: types.Position,
old_end: types.Position,
/// Where the text put in its place ends, in the text after.
new_end: types.Position,

/// The move of `c`, a replacement; null for a whole text.
pub fn of(c: types.ContentChange) ?Move {
    const r = c.range orelse return null;
    const lines: u32 = @intCast(std.mem.countScalar(u8, c.text, '\n'));
    const last = if (std.mem.findScalarLast(u8, c.text, '\n')) |at| c.text[at + 1 ..] else c.text;
    const units = types.utf16Length(last);
    return .{ .start = r.start, .old_end = r.end, .new_end = .{
        .line = r.start.line + lines,
        .character = if (lines == 0) r.start.character + units else units,
    } };
}

/// Where the place `p` is after the change. One in the text replaced stays
/// where it is when as many lines took its place, as several cursors'
/// typing replaces the text between them; else it is after what did.
fn place(self: Move, p: types.Position) types.Position {
    if (before(p, self.start)) return p;
    if (before(p, self.old_end)) return if (self.new_end.line == self.old_end.line) p else self.new_end;
    return .{
        .line = p.line - self.old_end.line + self.new_end.line,
        .character = if (p.line == self.old_end.line) p.character - self.old_end.character + self.new_end.character else p.character,
    };
}

/// Where the range `r` is after the change; what is typed at its end is
/// not in it.
pub fn range(self: Move, r: types.Range) types.Range {
    const start = self.place(r.start);
    const end = if (before(self.start, r.end)) self.place(r.end) else r.end;
    return .{ .start = start, .end = if (before(end, start)) start else end };
}

fn before(a: types.Position, b: types.Position) bool {
    return a.line < b.line or (a.line == b.line and a.character < b.character);
}

test {
    _ = @import("_test/move.zig");
}
