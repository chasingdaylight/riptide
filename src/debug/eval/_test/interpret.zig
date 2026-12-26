//! The interpreter on bytecode written by hand: the ops no expression of
//! the PDB converter's makes.

const std = @import("std");
const eval = @import("../__root__.zig");

const testing = std.testing;
const core = eval.core;

fn run(bytecode: []const u8) !core.Interpretation {
    var c: eval.Ctx = .init(testing.allocator);
    defer c.deinit();
    return eval.interpret.interpret(&c, bytecode);
}

fn op(o: core.EvalOp) u8 {
    return @backingInt(o);
}

const u_group: u8 = @backingInt(core.EvalTypeGroup.u);
const s_group: u8 = @backingInt(core.EvalTypeGroup.s);

test "Swap pushes the popped pair back exchanged" {
    // 1, 2, Swap, Sub: 2 - 1 (#326)
    const r = try run(&.{ op(.const_u8), 1, op(.const_u8), 2, op(.swap), op(.sub), u_group, 8 });
    try testing.expectEqual(core.InterpretationCode.good, r.code);
    try testing.expectEqual(@as(u64, 1), r.value.int);
    // a Swap with one value under it has nothing to exchange
    const short = try run(&.{ op(.const_u8), 1, op(.swap) });
    try testing.expectEqual(core.InterpretationCode.bad_op, short.code);
}

test "signed division and remainder by operand size" {
    // 0xfa is -6 as a byte; -6 / 4 is -1 and -6 % 4 is -2
    const q = try run(&.{ op(.const_u8), 0xfa, op(.const_u8), 4, op(.div), s_group, 1 });
    try testing.expectEqual(@as(i64, -1), q.value.sint);
    const r = try run(&.{ op(.const_u8), 0xfa, op(.const_u8), 4, op(.mod), s_group, 1 });
    try testing.expectEqual(@as(i64, -2), r.value.sint);
    // the minimum over -1 wraps rather than faulting
    const w = try run(&.{ op(.const_u8), 0x80, op(.const_u8), 0xff, op(.div), s_group, 1 });
    try testing.expectEqual(@as(i64, -128), w.value.sint);
    // unsigned stays unsigned
    const u = try run(&.{ op(.const_u8), 0xfa, op(.const_u8), 4, op(.div), u_group, 1 });
    try testing.expectEqual(@as(u64, 0xfa / 4), u.value.int);
}

test "a piece that is not known" {
    const nowhere = [_]u8{ op(.const_u8), 0, op(.partial_value_bit), 0xff, 0xff, 0xff, 0xff, 8, 0, 0, 0 };
    const known = [_]u8{ op(.const_u8), 7, op(.partial_value), 1, 0, 0, 0 };
    const end = [_]u8{ op(.partial_value), 0, 0, 0, 0 };
    const r = try run(&(known ++ nowhere ++ known ++ end));
    try testing.expectEqual(core.InterpretationCode.good, r.code);
    try testing.expectEqual(@as(u64, 0x070007), r.value.int);
    try testing.expectEqual(@as(u64, 0b010), r.unknown);
    // in a sum
    const sum = try run(&(known ++ nowhere ++ end ++ [_]u8{ op(.const_u8), 1, op(.add), u_group, 8 }));
    try testing.expectEqual(core.InterpretationCode.unknown_value, sum.code);
    // a register that cannot be read, in a piece and by itself
    const lost = [_]u8{ op(.reg_read), 1, 8, 0, 0 };
    const piece = try run(&(lost ++ [_]u8{ op(.partial_value), 8, 0, 0, 0 } ++ known ++ end));
    try testing.expectEqual(core.InterpretationCode.good, piece.code);
    try testing.expectEqual(@as(u64, 0xff), piece.unknown);
    try testing.expectEqual(core.InterpretationCode.bad_reg_read, (try run(&lost)).code);
}

test "a value in pieces" {
    // 0x1234 in two bytes, then 3 bits from bit 1 on of 0b1010
    const r = try run(&.{ op(.const_u16), 0x34, 0x12, op(.partial_value), 2, 0, 0, 0, op(.const_u8), 0b1010, op(.partial_value_bit), 1, 0, 0, 0, 3, 0, 0, 0 });
    try testing.expectEqual(core.InterpretationCode.good, r.code);
    try testing.expectEqual(@as(u64, 0x51234), r.value.int);
    // two of them, each ended, added
    const sum = try run(&.{
        op(.const_u8), 1,       op(.partial_value), 1, 0, 0, 0, op(.const_u8), 1, op(.partial_value), 1, 0, 0, 0, op(.partial_value), 0, 0, 0, 0,
        op(.const_u8), 2,       op(.partial_value), 1, 0, 0, 0, op(.const_u8), 3, op(.partial_value), 1, 0, 0, 0, op(.partial_value), 0, 0, 0, 0,
        op(.add),      u_group, 8,
    });
    try testing.expectEqual(core.InterpretationCode.good, sum.code);
    try testing.expectEqual(@as(u64, 0x101 + 0x302), sum.value.int);
    // a member read out of one, then the first piece of another
    const member = try run(&.{
        op(.const_u8),   1, op(.const_u8), 7, op(.partial_value), 1, 0, 0, 0, op(.const_u8), 9,       op(.partial_value), 1, 0, 0, 0,
        op(.value_read), 1, op(.const_u8), 5, op(.partial_value), 1, 0, 0, 0, op(.add),      u_group, 8,
    });
    try testing.expectEqual(@as(u64, 14), member.value.int);
    // no value to take, and more than one holds
    try testing.expectEqual(core.InterpretationCode.bad_op, (try run(&.{ op(.partial_value), 1, 0, 0, 0 })).code);
    try testing.expectEqual(core.InterpretationCode.bad_op, (try run(&.{ op(.const_u8), 1, op(.partial_value), 65, 0, 0, 0 })).code);
}
