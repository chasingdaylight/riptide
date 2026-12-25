//! The protocol's positions (a line, and a character in UTF-16 code units)
//! in a text buffer, both ways.

const std = @import("std");
const rstd = @import("rstd");

const Allocator = std.mem.Allocator;
const Buffer = rstd.text.Buffer;
const Position = rstd.lsp.types.Position;
const types = rstd.lsp.types;

/// The position of byte `off` of `buf`; `arena` holds its line.
pub fn positionAt(arena: Allocator, buf: *const Buffer, off: u64) Allocator.Error!Position {
    const at = @min(off, buf.len());
    const row = buf.lineOf(at);
    const before = try buf.slice(arena, .{ .min = buf.lineStart(row), .max = at });
    return .{ .line = std.math.lossyCast(u32, row), .character = types.utf16Length(before) };
}

/// The byte offset of `p` in `buf`, at most its line's end and the text's;
/// `arena` holds the line.
pub fn offsetAt(arena: Allocator, buf: *const Buffer, p: Position) Allocator.Error!u64 {
    if (p.line >= buf.lineCount()) return buf.len();
    const line = buf.lineRange(p.line);
    return line.min + types.byteColumn(try buf.slice(arena, line), p.character);
}
