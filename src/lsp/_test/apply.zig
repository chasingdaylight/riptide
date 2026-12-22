//! A document's change applied as a server applies it, for the tests and
//! the fake server.

const std = @import("std");
const lsp = @import("rstd").lsp;

/// `old` with `c` applied, in `gpa`.
pub fn apply(gpa: std.mem.Allocator, old: []const u8, c: lsp.types.ContentChange) std.mem.Allocator.Error![]u8 {
    const r = c.range orelse return gpa.dupe(u8, c.text);
    const a = offsetOf(old, r.start);
    const b = @max(a, offsetOf(old, r.end));
    return std.mem.concat(gpa, u8, &.{ old[0..a], c.text, old[b..] });
}

/// The byte offset of `p` in `text`, at most its end.
pub fn offsetOf(text: []const u8, p: lsp.types.Position) usize {
    var line: u32 = 0;
    var start: usize = 0;
    while (line < p.line) : (line += 1) start = (std.mem.findScalarPos(u8, text, start, '\n') orelse return text.len) + 1;
    const end = std.mem.findScalarPos(u8, text, start, '\n') orelse text.len;
    return start + lsp.types.byteColumn(text[start..end], p.character);
}
