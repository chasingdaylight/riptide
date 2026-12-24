//! A value that `partial_value` puts together from the lowest bits up, one
//! piece at a time, where its first piece stood; the reference has no value
//! for one. A piece of no bits ends it, which `ir/location.zig` adds, so
//! that the pieces of another value do not go on with it.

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

/// Adds `bits` bits from bit `from` on of the top of `stack`; how many
/// values are left, null where there is no such piece.
pub fn take(c: *Composite, stack: []Value, bits: u64, from: u64) ?usize {
    if (bits == 0) {
        c.at = null;
        return stack.len;
    }
    if (stack.len == 0 or bits > 512 or from > 512 - bits) return null;
    const top = stack[stack.len - 1];
    const at = c.at orelse blk: {
        c.* = .{ .at = stack.len - 1 };
        stack[stack.len - 1] = .zero;
        break :blk stack.len - 1;
    };
    // a piece is one value
    if (c.bits > 512 - bits or stack.len - at > 2) return null;
    if (c.bits != 0 and stack.len - at != 2) return null;
    for (0..@intCast(bits)) |i| {
        const src: usize = @intCast(from + i);
        const dst: usize = @intCast(c.bits + i);
        const bit = top.bytes[src / 8] >> @intCast(src % 8) & 1;
        stack[at].bytes[dst / 8] |= bit << @intCast(dst % 8);
    }
    c.bits += bits;
    return at + 1;
}
