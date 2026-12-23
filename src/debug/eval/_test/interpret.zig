//! The interpreter on bytecode written by hand: the ops no expression of
//! the PDB converter's makes.

const std = @import("std");
const eval = @import("../__root__.zig");

const testing = std.testing;
const core = eval.core;

fn run(bytecode: []const u8) core.Interpretation {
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
    const r = run(&.{ op(.const_u8), 1, op(.const_u8), 2, op(.swap), op(.sub), u_group, 8 });
    try testing.expectEqual(core.InterpretationCode.good, r.code);
    try testing.expectEqual(@as(u64, 1), r.value.int);
    // a Swap with one value under it has nothing to exchange
    const short = run(&.{ op(.const_u8), 1, op(.swap) });
    try testing.expectEqual(core.InterpretationCode.bad_op, short.code);
}

test "signed division and remainder by operand size" {
    // 0xfa is -6 as a byte; -6 / 4 is -1 and -6 % 4 is -2
    const q = run(&.{ op(.const_u8), 0xfa, op(.const_u8), 4, op(.div), s_group, 1 });
    try testing.expectEqual(@as(i64, -1), q.value.sint);
    const r = run(&.{ op(.const_u8), 0xfa, op(.const_u8), 4, op(.mod), s_group, 1 });
    try testing.expectEqual(@as(i64, -2), r.value.sint);
    // the minimum over -1 wraps rather than faulting
    const w = run(&.{ op(.const_u8), 0x80, op(.const_u8), 0xff, op(.div), s_group, 1 });
    try testing.expectEqual(@as(i64, -128), w.value.sint);
    // unsigned stays unsigned
    const u = run(&.{ op(.const_u8), 0xfa, op(.const_u8), 4, op(.div), u_group, 1 });
    try testing.expectEqual(@as(u64, 0xfa / 4), u.value.int);
}
