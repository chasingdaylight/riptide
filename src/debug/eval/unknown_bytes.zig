//! What of a value is not known: a variable that optimized code keeps in
//! parts may have some of them nowhere. One bit for each of a value's 64
//! bytes, the lowest for the first. An operation on such a byte has no
//! value, rather than a wrong one; the reference has nothing of this.

const std = @import("std");
const core = @import("core.zig");

const EvalOp = core.EvalOp;
const Value = core.Value;

pub const all: u64 = ~@as(u64, 0);

/// The first `count` bytes.
pub fn low(count: u64) u64 {
    return if (count >= 64) all else (@as(u64, 1) << @intCast(count)) - 1;
}

/// The unknown bytes of what `op` with the immediate `imm` makes of `vals`,
/// whose own are `unknown`; null where it needs one of them.
pub fn through(op: EvalOp, imm: u64, vals: []const Value, unknown: []const u64) ?u64 {
    var any: u64 = 0;
    for (unknown) |u| any |= u;
    if (op == .value_read) {
        const off = vals[0].int;
        if (unknown[0] & low(8) != 0) return null;
        // none past the value's end is known either
        return (if (off >= 64) all else unknown[1] >> @intCast(off) | ~low(64 - off)) & low(imm);
    }
    // arithmetic is on 8 bytes
    if (any & low(8) == 0 or op == .swap or op == .pop) return 0;
    switch (op) {
        .trunc, .trunc_signed => return if (any & low((imm + 7) / 8) == 0) 0 else null,
        .rshift => {
            // as far as a bitfield's own bytes, which `bit_and` leaves
            const by = vals[1].int;
            if (unknown[1] & low(8) != 0 or by >= 64) return null;
            const u = (unknown[0] & low(8)) >> @intCast(by / 8);
            return if (by % 8 == 0) u else u | u >> 1;
        },
        .bit_and => {
            var left = any & low(8);
            for (0..8) |i| {
                for (vals, unknown) |v, u| {
                    if (u >> @intCast(i) & 1 == 0 and v.bytes[i] == 0) left &= ~(@as(u64, 1) << @intCast(i));
                }
            }
            return if (left == 0) 0 else null;
        },
        else => return null,
    }
}

/// Whether `code` goes on to take the value now to be pushed as a piece of
/// one, which can say that it is not known.
pub fn inPiece(code: []const u8) bool {
    var depth: usize = 1;
    var i: usize = 0;
    while (i < code.len) {
        const op: EvalOp = @fromBackingInt(code[i]);
        if (@backingInt(op) >= EvalOp.count) return false;
        const info = op.info();
        i += 1;
        if (i + info.decodes > code.len) return false;
        const imm = code[i..][0..info.decodes];
        i += info.decodes;
        switch (op) {
            .partial_value, .partial_value_bit => return depth == 1 and std.mem.findNone(u8, imm, "\x00") != null,
            .stop, .cond, .skip, .const_string => return false,
            .swap => {},
            .call_site_value => {
                i += std.mem.readInt(u32, imm[0..4], .little);
                depth += 1;
            },
            else => {
                if (depth < info.pops) return false;
                depth = depth - info.pops + info.pushes;
                if (depth == 0) return false;
            },
        }
    }
    return false;
}

test "eval unknown bytes" {
    try std.testing.expectEqual(0xff, low(8));
    try std.testing.expectEqual(all, low(64));
    // 4 bytes from the 6th on of a value whose 8th is not known
    try std.testing.expectEqual(0b100, through(.value_read, 4, &.{ .fromU64(6), .zero }, &.{ 0, 1 << 8 }));
    try std.testing.expectEqual(0b10, through(.value_read, 2, &.{ .fromU64(63), .zero }, &.{ 0, 0 }));
    try std.testing.expectEqual(null, through(.add, 0, &.{ .zero, .zero }, &.{ 0, 1 << 7 }));
    try std.testing.expectEqual(0, through(.add, 0, &.{ .zero, .zero }, &.{ 0, 1 << 8 }));
    try std.testing.expectEqual(0, through(.trunc, 32, &.{.zero}, &.{1 << 4}));
    try std.testing.expectEqual(null, through(.trunc, 32, &.{.zero}, &.{1 << 3}));
    // 3 bits from bit 9 on, beside a byte that is not known
    try std.testing.expectEqual(0b11, through(.rshift, 0, &.{ .zero, .fromU64(9) }, &.{ 0b100, 0 }));
    try std.testing.expectEqual(null, through(.bit_and, 0, &.{ .zero, .fromU64(7) }, &.{ 0b11, 0 }));
    try std.testing.expectEqual(0, through(.bit_and, 0, &.{ .zero, .fromU64(7) }, &.{ 0b10, 0 }));
}
