//! IR trees to op lists, op lists to bytecode, and the bytecode leaf of a
//! member access. Ported from the RAD Debugger's `eval/eval_ir.c` ("irtree
//! -> linear ops/bytecode", "leaf-bytecode expression extensions") at
//! d33d0a49 (MIT; Epic Games Tools).
// cspell:ignore irext irtree oplist

const std = @import("std");
const core = @import("../core.zig");
const build = @import("build.zig");
const expr_ = @import("../expr.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("../Ctx.zig");
const IrNode = core.IrNode;
const OpList = core.OpList;
const IrExtKind = core.IrExtKind;
const EvalOp = core.EvalOp;

/// `e_append_oplist_from_irtree`: `root`'s ops after `out`'s, a space
/// change where a node names a space other than the current one.
pub fn appendFromIrtree(c: *Ctx, a: Allocator, root: *const IrNode, current_space: *core.Space, out: *OpList) Allocator.Error!void {
    if (!root.space.eql(.{}) and !root.space.eql(current_space.*)) {
        current_space.* = root.space;
        try build.pushSetSpace(a, out, root.space);
    }
    const op = root.op;
    if (op == IrExtKind.bytecode) {
        try build.pushBytecode(a, out, root.string);
    } else if (op == IrExtKind.set_space) {
        const space = build.spaceFromValue(root.value);
        try build.pushSetSpace(a, out, space);
        var child = root.first;
        while (!child.isNil()) : (child = child.next) try appendFromIrtree(c, a, child, current_space, out);
        try build.pushSetSpace(a, out, space);
    } else if (op == IrExtKind.set_base_off) {
        try build.pushSetBaseOff(a, out, root.value.int);
    } else switch (op) {
        // invalid in an IR tree; the reference emits nothing
        .stop, .skip => {},
        .cond => {
            // the condition, `cond` over the right side, the right side
            // and a `skip` over the left, then the left side
            var cond = try fromIrtree(c, a, root.first);
            var left = try fromIrtree(c, a, root.first.next);
            var right = try fromIrtree(c, a, root.first.next.next);
            try build.pushOp(a, &right, .skip, .fromU64(left.encoded_size));
            build.concatInPlace(out, &cond);
            try build.pushOp(a, out, .cond, .fromU64(right.encoded_size));
            build.concatInPlace(out, &right);
            build.concatInPlace(out, &left);
        },
        .const_string => try build.pushStringLiteral(a, out, root.string),
        else => {
            if (@backingInt(op) >= EvalOp.count) return;
            const child_count = op.info().pops;
            var idx: u64 = 0;
            var child = root.first;
            while (!child.isNil() and idx < child_count) : ({
                child = child.next;
                idx += 1;
            }) try appendFromIrtree(c, a, child, current_space, out);
            try build.pushOp(a, out, op, root.value);
        },
    }
}

/// `e_oplist_from_irtree`: starting in the interpretation's primary space.
pub fn fromIrtree(c: *Ctx, a: Allocator, root: *const IrNode) Allocator.Error!OpList {
    var ops: OpList = .{};
    var space = c.interp.primary_space;
    try appendFromIrtree(c, a, root, &space, &ops);
    return ops;
}

/// `e_bytecode_from_oplist`. A string literal is written as the
/// interpreter reads it, its 8-byte size and then its bytes; the
/// reference writes a 1-byte size, which neither the op list's size nor
/// the interpreter expects.
pub fn bytecodeFromOplist(a: Allocator, oplist: *const OpList) Allocator.Error![]u8 {
    const out = try a.alloc(u8, @intCast(oplist.encoded_size));
    @memset(out, 0);
    var pos: usize = 0;
    var it = oplist.first;
    while (it) |op| : (it = op.next) {
        const opcode = op.opcode;
        var size: usize = 0;
        if (opcode == IrExtKind.bytecode) {
            size = op.string.len;
            @memcpy(out[pos..][0..size], op.string);
        } else if (opcode == IrExtKind.set_space) {
            size = 1 + @sizeOf(core.Space);
            out[pos] = @backingInt(opcode);
            @memcpy(out[pos + 1 ..][0..@sizeOf(core.Space)], op.value.bytes[0..@sizeOf(core.Space)]);
        } else if (opcode == IrExtKind.set_base_off) {
            size = 1 + @sizeOf(u64);
            out[pos] = @backingInt(opcode);
            @memcpy(out[pos + 1 ..][0..8], op.value.bytes[0..8]);
        } else if (opcode == .const_string) {
            const n: usize = @intCast(op.value.int);
            size = 1 + 8 + n;
            out[pos] = @backingInt(opcode);
            @memcpy(out[pos + 1 ..][0..8], op.value.bytes[0..8]);
            @memcpy(out[pos + 9 ..][0..n], op.string[0..n]);
        } else {
            const extra: usize = opcode.info().decodes;
            size = 1 + extra;
            out[pos] = @backingInt(opcode);
            @memcpy(out[pos + 1 ..][0..extra], op.value.bytes[0..extra]);
        }
        // the op list's size counts every op's bytes
        std.debug.assert(pos + size <= out.len);
        pos += size;
    }
    return out;
}

/// `e_expr_irext_member_access`: `lhs.member_name`, the left side as the
/// bytecode it was already lowered to.
pub fn irextMemberAccess(c: *Ctx, a: Allocator, lhs: *core.Expr, lhs_irtree: *const core.IrTreeAndType, member_name: []const u8) core.Error!*core.Expr {
    const root = try expr_.push(a, .member_access, .{});
    const lhs_bytecode = try expr_.push(a, .leaf_bytecode, lhs.range);
    const lhs_oplist = try fromIrtree(c, a, lhs_irtree.root);
    lhs_bytecode.string = try expr_.toString(c, a, lhs, "");
    lhs_bytecode.qualifier = lhs.qualifier;
    lhs_bytecode.space = lhs.space;
    lhs_bytecode.mode = lhs_irtree.mode;
    lhs_bytecode.type_key = lhs_irtree.type_key;
    lhs_bytecode.bytecode = try bytecodeFromOplist(a, &lhs_oplist);
    const rhs = try expr_.push(a, .leaf_identifier, .{});
    rhs.string = try a.dupe(u8, member_name);
    expr_.pushChild(root, lhs_bytecode);
    expr_.pushChild(root, rhs);
    return root;
}
