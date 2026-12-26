//! Building op lists and IR trees: the helpers the IR generator, the type
//! hooks and the location reader use, and the poisoning of expressions
//! being expanded. Ported from the RAD Debugger's `eval/eval_ir.c` ("op
//! list functions", "ir tree core building helpers", "ir subtree building
//! helpers", "rule tag poison checking") at d33d0a49 (MIT; Epic Games
//! Tools).

const std = @import("std");
const core = @import("../core.zig");
const keys = @import("../types/keys.zig");
const kinds = @import("../types/kinds.zig");
const cache = @import("../types/cache.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("../Ctx.zig");
const EvalOp = core.EvalOp;
const EvalTypeGroup = core.EvalTypeGroup;
const IrNode = core.IrNode;
const Op = core.Op;
const OpList = core.OpList;
const Value = core.Value;
const TypeKey = core.TypeKey;
const IrExtKind = core.IrExtKind;
const conversionKind = @import("rstd").rdi.eval.conversionKind;

fn pushOpNode(a: Allocator, list: *OpList, op: Op, size: u64) Allocator.Error!void {
    const n = try a.create(Op);
    n.* = op;
    if (list.last) |l| l.next = n else list.first = n;
    list.last = n;
    list.op_count += 1;
    list.encoded_size += size;
}

/// `e_oplist_push_op`.
pub fn pushOp(a: Allocator, list: *OpList, opcode: EvalOp, value: Value) Allocator.Error!void {
    try pushOpNode(a, list, .{ .opcode = opcode, .value = value }, 1 + @as(u64, opcode.info().decodes));
}

/// `e_oplist_push_uconst`: the narrowest constant that holds `x`.
pub fn pushUconst(a: Allocator, list: *OpList, x: u64) Allocator.Error!void {
    const op: EvalOp = if (x <= 0xFF) .const_u8 else if (x <= 0xFFFF) .const_u16 else if (x <= 0xFFFF_FFFF) .const_u32 else .const_u64;
    try pushOp(a, list, op, .fromU64(x));
}

/// `e_oplist_push_sconst`: the narrowest constant, sign-extended.
pub fn pushSconst(a: Allocator, list: *OpList, x: i64) Allocator.Error!void {
    const v: Value = .fromU64(@bitCast(x));
    if (-0x80 <= x and x <= 0x7F) {
        try pushOp(a, list, .const_u8, v);
        try pushOp(a, list, .trunc_signed, .fromU64(8));
    } else if (-0x8000 <= x and x <= 0x7FFF) {
        try pushOp(a, list, .const_u16, v);
        try pushOp(a, list, .trunc_signed, .fromU64(16));
    } else if (-0x8000_0000 <= x and x <= 0x7FFF_FFFF) {
        try pushOp(a, list, .const_u32, v);
        try pushOp(a, list, .trunc_signed, .fromU64(32));
    } else {
        try pushOp(a, list, .const_u64, v);
    }
}

/// `e_oplist_push_bytecode`: bytecode copied as it is.
pub fn pushBytecode(a: Allocator, list: *OpList, bytecode: []const u8) Allocator.Error!void {
    try pushOpNode(a, list, .{ .opcode = IrExtKind.bytecode, .string = bytecode }, bytecode.len);
}

/// `e_oplist_push_set_space`.
pub fn pushSetSpace(a: Allocator, list: *OpList, space: core.Space) Allocator.Error!void {
    try pushOpNode(a, list, .{ .opcode = IrExtKind.set_space, .value = valueFromSpace(space) }, 1 + @sizeOf(core.Space));
}

/// `e_oplist_push_set_base_off`.
pub fn pushSetBaseOff(a: Allocator, list: *OpList, off: u64) Allocator.Error!void {
    try pushOpNode(a, list, .{ .opcode = IrExtKind.set_base_off, .value = .fromU64(off) }, 1 + @sizeOf(u64));
}

/// `e_oplist_push_string_literal`: at most 64 bytes of `string` are kept.
pub fn pushStringLiteral(a: Allocator, list: *OpList, string: []const u8) Allocator.Error!void {
    const n: u64 = @min(string.len, 64);
    const opcode: EvalOp = .const_string;
    try pushOpNode(a, list, .{ .opcode = opcode, .string = string, .value = .fromU64(n) }, 1 + @as(u64, opcode.info().decodes) + n);
}

/// `e_oplist_concat_in_place`.
pub fn concatInPlace(dst: *OpList, to_push: *OpList) void {
    if (to_push.first != null and dst.first != null) {
        if (dst.last) |l| l.next = to_push.first;
        dst.last = to_push.last;
        dst.op_count += to_push.op_count;
        dst.encoded_size += to_push.encoded_size;
    } else if (dst.first == null) {
        dst.* = to_push.*;
    }
    to_push.* = .{};
}

/// A space as an immediate (`MemoryCopy` of the space into a value).
pub fn valueFromSpace(space: core.Space) Value {
    var v: Value = .zero;
    @memcpy(v.bytes[0..@sizeOf(core.Space)], std.mem.asBytes(&space));
    return v;
}

/// The space a `set_space` immediate holds.
pub fn spaceFromValue(v: Value) core.Space {
    var s: core.Space = .{};
    @memcpy(std.mem.asBytes(&s), v.bytes[0..@sizeOf(core.Space)]);
    return s;
}

/// `e_push_irnode`.
pub fn node(a: Allocator, op: EvalOp) Allocator.Error!*IrNode {
    const n = try a.create(IrNode);
    n.* = .{ .first = core.irnode_nil, .last = core.irnode_nil, .next = core.irnode_nil, .op = op };
    return n;
}

/// `e_irnode_push_child`: nothing where either is nil.
pub fn pushChild(parent: *IrNode, child: *IrNode) void {
    if (parent.isNil() or child.isNil()) return;
    if (parent.last.isNil()) parent.first = child else parent.last.next = child;
    parent.last = child;
    child.next = core.irnode_nil;
}

/// `n` for a tree of its own: a `$` hands the same node to each of its
/// uses, and a child's `next` is its parent's. The reference shares it, and
/// loses the offset of `$.a` in `$.a - $.b`.
pub fn ownNode(a: Allocator, n: *IrNode) Allocator.Error!*IrNode {
    if (n.isNil()) return n;
    const copy = try a.create(IrNode);
    copy.* = n.*;
    copy.next = core.irnode_nil;
    return copy;
}

/// `e_irtree_const_u`.
pub fn constU(a: Allocator, v: u64) Allocator.Error!*IrNode {
    const op: EvalOp = if (v < 0x100) .const_u8 else if (v < 0x10000) .const_u16 else if (v < 0x1_0000_0000) .const_u32 else .const_u64;
    const n = try node(a, op);
    n.value.int = v;
    return n;
}

/// `e_irtree_leaf_u128`.
pub fn leafU128(a: Allocator, v: [2]u64) Allocator.Error!*IrNode {
    const n = try node(a, .const_u128);
    n.value.u128 = v;
    return n;
}

/// `e_irtree_unary_op`.
pub fn unaryOp(a: Allocator, op: EvalOp, group: EvalTypeGroup, child: *IrNode) Allocator.Error!*IrNode {
    const n = try node(a, op);
    n.value.int = @backingInt(group);
    pushChild(n, child);
    return n;
}

/// `e_irtree_binary_op`: the immediate is the group, then the operand size.
pub fn binaryOp(a: Allocator, op: EvalOp, group: EvalTypeGroup, operand_size: u64, l: *IrNode, r: *IrNode) Allocator.Error!*IrNode {
    const n = try node(a, op);
    n.value.bytes[0] = @backingInt(group);
    n.value.bytes[1] = @truncate(operand_size);
    pushChild(n, l);
    pushChild(n, r);
    return n;
}

/// `e_irtree_binary_op_u`.
pub fn binaryOpU(a: Allocator, op: EvalOp, operand_size: u64, l: *IrNode, r: *IrNode) Allocator.Error!*IrNode {
    return binaryOp(a, op, .u, operand_size, l, r);
}

/// `e_irtree_conditional`.
pub fn conditional(a: Allocator, cond: *IrNode, l: *IrNode, r: *IrNode) Allocator.Error!*IrNode {
    const n = try node(a, .cond);
    pushChild(n, cond);
    pushChild(n, l);
    pushChild(n, r);
    return n;
}

/// `e_irtree_bytecode_no_copy`.
pub fn bytecodeNoCopy(a: Allocator, bytecode: []const u8) Allocator.Error!*IrNode {
    const n = try node(a, IrExtKind.bytecode);
    n.string = bytecode;
    return n;
}

/// `e_irtree_string_literal`.
pub fn stringLiteral(a: Allocator, string: []const u8) Allocator.Error!*IrNode {
    const n = try node(a, .const_string);
    n.string = string;
    return n;
}

/// `e_irtree_set_space`.
pub fn setSpace(a: Allocator, space: core.Space, child: *IrNode) Allocator.Error!*IrNode {
    const n = try node(a, IrExtKind.set_space);
    n.value = valueFromSpace(space);
    pushChild(n, child);
    return n;
}

/// `e_irtree_mem_read_type`: at most 64 bytes.
pub fn memReadType(c: *Ctx, a: Allocator, child: *IrNode, type_key: TypeKey) Allocator.Error!*IrNode {
    const n = try node(a, .mem_read);
    n.value.int = @min(64, keys.byteSizeFromKey(c, type_key));
    pushChild(n, child);
    return n;
}

/// `e_irtree_convert_lo`.
pub fn convertLo(a: Allocator, child: *IrNode, out: EvalTypeGroup, in: EvalTypeGroup) Allocator.Error!*IrNode {
    const n = try node(a, .convert);
    n.value.int = @as(u64, @backingInt(in)) | (@as(u64, @backingInt(out)) << 8);
    pushChild(n, child);
    return n;
}

/// `e_irtree_trunc`: to the bits of `type_key`, sign-extended for signed kinds.
pub fn trunc(c: *Ctx, a: Allocator, child: *IrNode, type_key: TypeKey) Allocator.Error!*IrNode {
    const byte_size = keys.byteSizeFromKey(c, type_key);
    if (byte_size >= 64) return child;
    const op: EvalOp = if (kinds.isSigned(keys.kindFromKey(type_key))) .trunc_signed else .trunc;
    const n = try node(a, op);
    n.value.int = byte_size << 3;
    pushChild(n, child);
    return n;
}

/// `e_irtree_convert_hi`: a conversion where the groups need one, then a
/// truncation to a narrower integer.
pub fn convertHi(c: *Ctx, a: Allocator, child: *IrNode, out: TypeKey, in: TypeKey) Allocator.Error!*IrNode {
    var result = child;
    const in_kind = keys.kindFromKey(in);
    const out_kind = keys.kindFromKey(out);
    const in_group = kinds.typeGroup(in_kind);
    const out_group = kinds.typeGroup(out_kind);
    if (conversionKind(in_group, out_group) == .legal) result = try convertLo(a, result, out_group, in_group);
    if (keys.byteSizeFromKey(c, out) < keys.byteSizeFromKey(c, in) and kinds.isInteger(out_kind)) result = try trunc(c, a, result, out);
    return result;
}

/// The `size` bytes at `offset` of the value `from`, which has no place.
pub fn valueRead(a: Allocator, from: *IrNode, offset: *IrNode, size: u64) Allocator.Error!*IrNode {
    const out = try node(a, .value_read);
    out.value.int = size;
    pushChild(out, offset);
    pushChild(out, from);
    return out;
}

/// `e_irtree_resolve_to_value`: an offset read from its space (registers
/// leave the process's space selected), and a bitfield shifted and masked.
pub fn resolveToValue(c: *Ctx, a: Allocator, from_mode: core.Mode, tree: *IrNode, type_key: TypeKey) core.Error!*IrNode {
    var result = tree;
    if (from_mode == .offset) result = try memReadType(c, a, tree, type_key);
    if (from_mode == .offset and tree.space.eql(c.base.thread_reg_space)) result = try setSpace(a, c.base.thread_process_space, result);
    if (keys.kindFromKey(type_key) == .bitfield) {
        const t = try cache.typeFromKey(c, type_key);
        if (t.byte_size <= @sizeOf(u64)) {
            var mask: u64 = 0;
            var idx: u64 = 0;
            while (idx < t.count and idx < 64) : (idx += 1) mask |= @as(u64, 1) << @intCast(idx);
            result = try binaryOpU(a, .rshift, t.byte_size, result, try constU(a, t.off));
            result = try binaryOpU(a, .bit_and, t.byte_size, result, try constU(a, mask));
        }
    }
    return result;
}

/// `e_expr_is_poisoned`.
pub fn isPoisoned(c: *const Ctx, expr: *const core.Expr) bool {
    return (c.used_exprs.get(expr) orelse 0) != 0;
}

/// `e_expr_poison`.
pub fn poison(c: *Ctx, expr: *const core.Expr) Allocator.Error!void {
    const gop = try c.used_exprs.getOrPut(c.arena(), expr);
    gop.value_ptr.* = if (gop.found_existing) gop.value_ptr.* + 1 else 1;
}

/// `e_expr_unpoison`.
pub fn unpoison(c: *Ctx, expr: *const core.Expr) void {
    if (c.used_exprs.getPtr(expr)) |n| n.* -|= 1;
}
