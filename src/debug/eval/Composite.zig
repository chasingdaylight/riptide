//! A value that `partial_value` puts together from the lowest bits up, one
//! piece at a time, where its first piece stood; the reference has no value
//! for one. A piece of no bits ends it, which `ir/location.zig` adds, so
//! that the pieces of another value do not go on with it. Which bytes are
//! not known is kept beside each value, one bit for a byte.

const rstd = @import("rstd");
const core = @import("core.zig");

const Value = core.Value;
const Composite = @This();

/// Its place in the stack, null while there is none.
at: ?usize = null,
bits: u64 = 0,

/// An operation has taken all but `count` values.
pub fn below(c: *Composite, count: usize) void {
    const at = c.at orelse return;
    if (count <= at) c.at = null;
}

/// Adds `bits` bits from bit `from` on of the top of `stack`, whose unknown
/// bytes `unknown` has, or bits that are not known; how many values are
/// left, null where there is no such piece.
pub fn take(c: *Composite, stack: []Value, unknown: []u64, bits: u64, from: u64) ?usize {
    if (bits == 0) {
        c.at = null;
        return stack.len;
    }
    const nowhere = from == rstd.rdi.eval.unknown_piece;
    if (stack.len == 0 or bits > 512 or (from > 512 - bits and !nowhere)) return null;
    const top = stack[stack.len - 1];
    const top_unknown = unknown[stack.len - 1];
    const at = c.at orelse blk: {
        c.* = .{ .at = stack.len - 1 };
        stack[stack.len - 1] = .zero;
        unknown[stack.len - 1] = 0;
        break :blk stack.len - 1;
    };
    // a piece is one value
    if (c.bits > 512 - bits or stack.len - at > 2) return null;
    if (c.bits != 0 and stack.len - at != 2) return null;
    for (0..@intCast(bits)) |i| {
        const dst: usize = @intCast(c.bits + i);
        const dst_byte = @as(u64, 1) << @intCast(dst / 8);
        if (nowhere) {
            unknown[at] |= dst_byte;
            continue;
        }
        const src: usize = @intCast(from + i);
        if (top_unknown >> @intCast(src / 8) & 1 != 0) unknown[at] |= dst_byte;
        const bit = top.bytes[src / 8] >> @intCast(src % 8) & 1;
        stack[at].bytes[dst / 8] |= bit << @intCast(dst % 8);
    }
    c.bits += bits;
    return at + 1;
}
