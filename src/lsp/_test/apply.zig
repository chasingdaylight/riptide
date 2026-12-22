//! A document's change applied as a server applies it, for the tests and
//! the fake server.

const std = @import("std");
const lsp = @import("rstd").lsp;

/// `old` with `c` applied, in `gpa`.
pub fn apply(gpa: std.mem.Allocator, old: []const u8, c: lsp.types.ContentChange) std.mem.Allocator.Error![]u8 {
    const r = c.range orelse return gpa.dupe(u8, c.text);
    const a = lsp.types.offsetOf(old, r.start);
    const b = @max(a, lsp.types.offsetOf(old, r.end));
    return std.mem.concat(gpa, u8, &.{ old[0..a], c.text, old[b..] });
}
