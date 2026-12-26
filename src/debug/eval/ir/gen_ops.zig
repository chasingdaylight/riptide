//! The operators' generators: dereference, address-of, casts, `sizeof`,
//! `typeof`, `symbolof`, byte swaps, unary and binary arithmetic (with
//! pointer arithmetic), and the ternary. Ported from the RAD Debugger's
//! `eval/eval_ir.c` (their cases of `e_push_irtree_and_type_from_expr`)
//! at d33d0a49 (MIT; Epic Games Tools).

const std = @import("std");
const rstd = @import("rstd");
const core = @import("../core.zig");
const build = @import("builder.zig");
const gen = @import("gen.zig");
const keys = @import("../types/keys.zig");
const kinds = @import("../types/kinds.zig");
const ops = @import("../types/ops.zig");
const cache = @import("../types/cache.zig");

const Expr = core.Expr;
const IrTreeAndType = core.IrTreeAndType;
const TypeKey = core.TypeKey;
const Unwrap = ops.Unwrap;
const Error = core.Error;
const rdi_eval = rstd.rdi.eval;

/// The `deref` case.
pub fn deref(g: *gen.Gen, expr: *Expr, result: *IrTreeAndType) Error!void {
    const c = g.c;
    const r_expr = expr.first;
    var r = try g.subDefault(r_expr);
    result.msgs.concatInPlace(&r.msgs);
    const r_type = try ops.unwrap(c, r.type_key, Unwrap.all_decorative & ~Unwrap.enums);
    const r_kind = keys.kindFromKey(r_type);
    const r_direct = try ops.unwrap(c, r_type, Unwrap.all & ~Unwrap.enums);
    const r_direct_size = keys.byteSizeFromKey(c, r_direct);
    const ptr_like = r_kind == .ptr or r_kind == .lref or r_kind == .rref;

    if (r.root.op == .stop) return;
    if (r_direct_size == 0 and ptr_like) return g.msg(result, r_expr.range, "Cannot dereference pointers of zero-sized types.");
    if (r_direct_size == 0 and r_kind == .array) return g.msg(result, r_expr.range, "Cannot dereference arrays of zero-sized types.");
    if (r_kind != .array and !ptr_like) return g.msg(result, r_expr.range, "Cannot dereference this type.");

    if (r_kind == .array and r.mode == .value) {
        // the first element of an array that has no place
        result.root = try build.valueRead(g.a, r.root, try build.constU(g.a, 0), r_direct_size);
        result.type_key = r_direct;
        result.mode = .value;
        return;
    }

    var new_tree = r.root;
    if (r.mode != .value and ptr_like) new_tree = try build.resolveToValue(c, g.a, r.mode, r.root, r_type);
    result.root = new_tree;
    result.type_key = r_direct;
    result.mode = if (r.mode != .null) .offset else .null;
}

/// The `address` case.
pub fn address(g: *gen.Gen, expr: *Expr, result: *IrTreeAndType) Error!void {
    const c = g.c;
    var r = try g.subDefault(expr.first);
    result.msgs.concatInPlace(&r.msgs);
    const r_unwrapped = try ops.unwrap(c, r.type_key, Unwrap.all_decorative & ~Unwrap.enums);
    if (r.root.op == .stop) return;
    if (r_unwrapped.isZero()) return;
    // the reference takes the value for one
    if (r.mode == .value and isPlaceless(expr.first, r.root, keys.kindFromKey(r_unwrapped))) {
        return g.msg(result, expr.range, "This has no address: it is not in memory.");
    }
    result.root = r.root;
    result.type_key = try keys.consPtr(c, c.base.primary_module.arch, r_unwrapped, 1, 0);
    result.mode = .value;
}

/// Whether a value was read from a variable that has no place of its own,
/// rather than computed as an address.
fn isPlaceless(expr: *const Expr, root: *const core.IrNode, kind: core.TypeKind) bool {
    return root.op == .value_read or switch (kind) {
        .function => false,
        .@"struct", .@"union", .class, .array => true,
        else => expr.kind == .leaf_identifier,
    };
}

/// The `cast` case: a conversion where the groups need one, a truncation
/// to a narrower integer.
pub fn cast(g: *gen.Gen, expr: *Expr, result: *IrTreeAndType) Error!void {
    const c = g.c;
    const cast_type_expr = expr.first;
    const casted_expr = cast_type_expr.next;
    var cast_tree = try g.subDefault(cast_type_expr);
    result.msgs.concatInPlace(&cast_tree.msgs);
    const cast_type = cast_tree.type_key;
    const cast_kind = keys.kindFromKey(cast_type);
    const cast_unwrapped_kind = keys.kindFromKey(try ops.unwrap(c, cast_type, Unwrap.all_decorative));
    const cast_size = keys.byteSizeFromKey(c, cast_type);
    var casted = try g.subDefault(casted_expr);
    result.msgs.concatInPlace(&casted.msgs);
    const casted_type = try ops.unwrap(c, casted.type_key, Unwrap.all_decorative);
    const casted_unwrapped_kind = keys.kindFromKey(try ops.unwrap(c, casted_type, Unwrap.bitfields | Unwrap.all_decorative));
    const casted_size = keys.byteSizeFromKey(c, casted_type);
    const in_group = kinds.typeGroup(casted_unwrapped_kind);
    const out_group = kinds.typeGroup(cast_unwrapped_kind);
    const rule = rdi_eval.conversionKind(in_group, out_group);

    if (casted.root.op == .stop) return;
    if (cast_kind == .null) return;
    if (rule != .noop and rule != .legal) {
        const text = if (@backingInt(rule) < rdi_eval.EvalConversionKind.count) rule.explanation() else "Unknown cast conversion rule.";
        return g.msg(result, expr.range, text);
    }

    const in_tree = try build.resolveToValue(c, g.a, casted.mode, casted.root, casted_type);
    var new_tree = in_tree;
    if (rule == .legal) new_tree = try build.convertLo(g.a, in_tree, out_group, in_group);
    // the reference truncates the unconverted value here
    if (cast_size < casted_size and kinds.isInteger(cast_unwrapped_kind)) new_tree = try build.trunc(c, g.a, in_tree, cast_type);
    result.root = new_tree;
    result.type_key = cast_type;
    result.mode = .value;
}

/// The `sizeof` case.
pub fn sizeof(g: *gen.Gen, expr: *Expr, result: *IrTreeAndType) Error!void {
    const c = g.c;
    var r = try g.sub(gen.default_rule, true, true, expr.first);
    result.msgs.concatInPlace(&r.msgs);
    if (r.type_key.isZero() or keys.kindFromKey(r.type_key) == .null) return;
    result.root = try build.constU(g.a, keys.byteSizeFromKey(c, r.type_key));
    result.type_key = keys.basic(.u64);
    result.mode = .value;
}

/// The `typeof` case: the type of the first result that is not a hook's.
pub fn typeof(g: *gen.Gen, expr: *Expr, result: *IrTreeAndType) Error!void {
    var r = try g.sub(gen.default_rule, true, true, expr.first);
    result.msgs.concatInPlace(&r.msgs);
    var type_key = r.type_key;
    var it: ?*const IrTreeAndType = &r;
    while (it) |t| : (it = t.prev) {
        type_key = t.type_key;
        if (!t.auto_hook) break;
    }
    result.root = try build.constU(g.a, 0);
    result.type_key = type_key;
    result.mode = .null;
}

/// The `symbolof` case: the procedure or global at the value's address,
/// as its address and type.
pub fn symbolof(g: *gen.Gen, expr: *Expr, result: *IrTreeAndType) Error!void {
    const c = g.c;
    const r = try g.subDefault(expr.first);
    const value_tree = try build.resolveToValue(c, g.a, r.mode, r.root, r.type_key);
    const interp = try g.interpretTree(value_tree);
    if (interp.code == .unknown_value) return g.msg(result, expr.range, interp.code.displayString());
    for (c.base.modules) |*m| {
        if (!(interp.space.eql(m.space) and m.vaddr_range.min <= interp.value.int and interp.value.int < m.vaddr_range.max)) continue;
        const rdi = c.dbgInfoFromModule(m).rdi;
        const voff = interp.value.int - m.vaddr_range.min;
        const p = rdi.procedureFromVoff(voff);
        const gv = rdi.globalVariableFromVoff(voff);
        var type_idx: u32 = 0;
        var new_vaddr: u64 = 0;
        if (p.name_string_idx != 0) {
            type_idx = p.type_idx;
            new_vaddr = m.vaddr_range.min + rdi.firstVoffFromProcedure(p);
        } else if (gv.name_string_idx != 0 and rstd.rdi.location.kind(gv.location) == .module_off) {
            type_idx = gv.type_idx;
            new_vaddr = m.vaddr_range.min + rstd.rdi.location.voff(gv.location);
        }
        if (type_idx != 0) {
            const t = rdi.element(.type_nodes, type_idx);
            result.root = try build.constU(g.a, new_vaddr);
            result.mode = .value;
            result.type_key = keys.ext(keys.kindFromRdi(t.kind), type_idx, m.dbg_info_num);
        }
        break;
    }
}

/// The `byte_swap` case.
pub fn byteSwap(g: *gen.Gen, expr: *Expr, result: *IrTreeAndType) Error!void {
    const c = g.c;
    var r = try g.subDefault(expr.first);
    result.msgs.concatInPlace(&r.msgs);
    const r_type = try ops.unwrap(c, r.type_key, Unwrap.all_decorative);
    const size = keys.byteSizeFromKey(c, r_type);
    if (!kinds.isInteger(keys.kindFromKey(r_type)) or (size != 8 and size != 4 and size != 2)) {
        return g.msg(result, expr.range, "Byteswapping this type is not supported.");
    }
    const n = try build.node(g.a, .byte_swap);
    build.pushChild(n, try build.resolveToValue(c, g.a, r.mode, r.root, r_type));
    n.value.int = size;
    result.root = n;
    result.mode = .value;
    result.type_key = r_type;
}

/// The `neg`, `bit_not` and `log_not` cases: promoted, except that `!`
/// gives a `bool`.
pub fn unary(g: *gen.Gen, expr: *Expr, result: *IrTreeAndType) Error!void {
    const c = g.c;
    var r = try g.subDefault(expr.first);
    result.msgs.concatInPlace(&r.msgs);
    const r_type = try ops.unwrap(c, r.type_key, Unwrap.all_decorative);
    const r_group = kinds.typeGroup(keys.kindFromKey(r_type));
    const promoted = if (expr.kind == .log_not) keys.basic(.bool) else ops.promote(r_type);
    const op = expr.kind.opcode();
    if (r.root.op == .stop) return;
    if (!op.typeGroupCompatible(r_group)) return g.msg(result, expr.range, "Cannot use this operator on this type.");
    var in_tree = try build.resolveToValue(c, g.a, r.mode, r.root, r_type);
    in_tree = try build.convertHi(c, g.a, in_tree, promoted, r_type);
    result.root = try build.unaryOp(g.a, op, r_group, in_tree);
    result.type_key = promoted;
    result.mode = .value;
}

const ArithPath = enum { normal, ptr_add, ptr_sub, ptr_array_compare, type_compare };

/// The binary operators' case.
pub fn binary(g: *gen.Gen, expr: *Expr, result: *IrTreeAndType) Error!void {
    const c = g.c;
    const kind = expr.kind;
    const op = kind.opcode();
    const is_comparison = kind.isComparison();
    var l = try g.subDefault(expr.first);
    var r = try g.subDefault(expr.first.next);
    result.msgs.concatInPlace(&l.msgs);
    result.msgs.concatInPlace(&r.msgs);
    var l_type = try ops.unwrap(c, l.type_key, Unwrap.all_decorative);
    var r_type = try ops.unwrap(c, r.type_key, Unwrap.all_decorative);
    var l_kind = keys.kindFromKey(l_type);
    var r_kind = keys.kindFromKey(r_type);
    const l_size = keys.byteSizeFromKey(c, l_type);
    const r_size = keys.byteSizeFromKey(c, r_type);
    const operand_size = @max(l_size, r_size);

    // bitfields and registers as plain arithmetic types
    if (l_kind == .bitfield) {
        l.root = try build.resolveToValue(c, g.a, l.mode, l.root, l.type_key);
        l_type = try ops.unwrap(c, try ops.direct(c, l.type_key), Unwrap.all_decorative);
        // the reference takes the right side's kind here, a slip
        l_kind = keys.kindFromKey(l_type);
        l.mode = .value;
    }
    if (r_kind == .bitfield) {
        r.root = try build.resolveToValue(c, g.a, r.mode, r.root, r.type_key);
        r_type = try ops.unwrap(c, try ops.direct(c, r.type_key), Unwrap.all_decorative);
        r_kind = keys.kindFromKey(r_type);
        r.mode = .value;
    }
    if (l_type.kind == .reg) {
        l_kind = .u64;
        l_type = keys.basic(l_kind);
    }
    if (r_type.kind == .reg) {
        r_kind = .u64;
        r_type = keys.basic(r_kind);
    }

    const l_is_decay = l_kind == .array and l.mode == .offset;
    const l_is_ptr_like = l_kind == .ptr or l_is_decay;
    const r_is_decay = r_kind == .array and r.mode == .offset;
    const r_is_ptr_like = r_kind == .ptr or r_is_decay;
    const l_group = kinds.typeGroup(l_kind);
    const r_group = kinds.typeGroup(r_kind);
    if (l.root.op == .stop or r.root.op == .stop) return;

    var mul_rptr = false;
    var path: ArithPath = .normal;
    switch (kind) {
        .add => {
            if (l_is_ptr_like and kinds.isInteger(r_kind)) path = .ptr_add;
            // an integer plus a pointer; the reference tests the left side
            // twice here (a slip), so that case never holds there
            if (r_is_ptr_like and kinds.isInteger(l_kind)) {
                path = .ptr_add;
                mul_rptr = true;
            }
        },
        .sub => {
            if (l_is_ptr_like and kinds.isInteger(r_kind)) path = .ptr_add;
            if (l_is_ptr_like and r_is_ptr_like) {
                const ld = keys.byteSizeFromKey(c, try ops.unwrap(c, l_type, Unwrap.all));
                const rd = keys.byteSizeFromKey(c, try ops.unwrap(c, r_type, Unwrap.all));
                if (ld == rd) path = .ptr_sub;
            }
        },
        .eq_eq, .nt_eq => {
            if (l_kind == .array and (r_kind == .ptr or r_is_decay)) path = .ptr_array_compare;
            if (r_kind == .array and (l_kind == .ptr or l_is_decay)) path = .ptr_array_compare;
            if (l.mode == .null and r.mode == .null) path = .type_compare;
        },
        else => {},
    }

    switch (path) {
        .normal => {
            if (!op.typeGroupCompatible(l_group) or !op.typeGroupCompatible(r_group)) return g.msg(result, expr.range, "Cannot use this operator on this type.");
            const final_type = if (is_comparison) keys.basic(.bool) else l_type;
            var lv = try build.resolveToValue(c, g.a, l.mode, l.root, l_type);
            var rv = try build.resolveToValue(c, g.a, r.mode, r.root, r_type);
            lv = try build.convertHi(c, g.a, lv, l_type, l_type);
            rv = try build.convertHi(c, g.a, rv, l_type, r_type);
            result.root = try build.binaryOp(g.a, op, l_group, operand_size, lv, rv);
            result.type_key = final_type;
            result.mode = .value;
        },
        .ptr_add => {
            var ptr_tree = &l;
            var int_tree = &r;
            var ptr_size = l_size;
            var ptr_is_decay = l_is_decay;
            if (mul_rptr) {
                ptr_tree = &r;
                ptr_size = r_size;
                int_tree = &l;
                ptr_is_decay = r_is_decay;
            }
            const direct_type = try ops.unwrap(c, ptr_tree.type_key, Unwrap.all);
            const direct_size = keys.byteSizeFromKey(c, direct_type);
            var ptr_root = ptr_tree.root;
            if (!ptr_is_decay) ptr_root = try build.resolveToValue(c, g.a, ptr_tree.mode, ptr_root, ptr_tree.type_key);
            var int_root = try build.resolveToValue(c, g.a, int_tree.mode, int_tree.root, int_tree.type_key);
            if (direct_size > 1) int_root = try build.binaryOpU(g.a, .mul, ptr_size, int_root, try build.constU(g.a, direct_size));
            var ptr_type = ptr_tree.type_key;
            const ptr_info = try cache.typeFromKey(c, ptr_type);
            if (ptr_info.flags != 0) ptr_type = try keys.consPtr(c, ptr_info.arch, ptr_info.direct_type_key, 1, 0);
            if (ptr_is_decay) ptr_type = try keys.consPtr(c, c.base.primary_module.arch, direct_type, 1, 0);
            result.root = try build.binaryOpU(g.a, op, ptr_size, ptr_root, int_root);
            result.type_key = ptr_type;
            result.mode = .value;
        },
        .ptr_sub => {
            const direct_size = keys.byteSizeFromKey(c, try ops.unwrap(c, l_type, Unwrap.all));
            var l_root = l.root;
            var r_root = r.root;
            if (!l_is_decay) l_root = try build.resolveToValue(c, g.a, l.mode, l_root, l_type);
            if (!r_is_decay) r_root = try build.resolveToValue(c, g.a, r.mode, r_root, r_type);
            var new_tree = try build.binaryOpU(g.a, op, l_size, l_root, r_root);
            if (direct_size > 1) new_tree = try build.binaryOpU(g.a, .div, l_size, new_tree, try build.constU(g.a, direct_size));
            result.root = new_tree;
            result.type_key = keys.basic(.u64);
            result.mode = .value;
        },
        .ptr_array_compare => {
            var ptr_is_decay = l_is_decay;
            var ptr_tree = &l;
            var arr_tree = &r;
            var ptr_size = l_size;
            if (l_kind == .array and l.mode == .value) {
                ptr_is_decay = r_is_decay;
                ptr_tree = &r;
                arr_tree = &l;
                ptr_size = r_size;
            }
            var ptr_root = ptr_tree.root;
            if (!ptr_is_decay) ptr_root = try build.resolveToValue(c, g.a, ptr_tree.mode, ptr_tree.root, ptr_tree.type_key);
            const mem_root = try build.memReadType(c, g.a, ptr_root, arr_tree.type_key);
            result.root = try build.binaryOp(g.a, op, .other, ptr_size, mem_root, arr_tree.root);
            result.type_key = keys.basic(.bool);
            result.mode = .value;
        },
        .type_compare => {
            result.root = try build.constU(g.a, @intFromBool(try ops.match(c, l_type, r_type)));
            result.type_key = keys.basic(.bool);
            result.mode = .value;
        },
    }
}

/// The `ternary` case: where both sides have one type, a conditional
/// tree; else the condition is interpreted now and one side taken.
pub fn ternary(g: *gen.Gen, expr: *Expr, result: *IrTreeAndType) Error!void {
    const c = g.c;
    const c_expr = expr.first;
    const l_expr = c_expr.next;
    const r_expr = l_expr.next;
    var ct = try g.subDefault(c_expr);
    var lt = try g.subDefault(l_expr);
    var rt = try g.subDefault(r_expr);
    result.msgs.concatInPlace(&ct.msgs);
    result.msgs.concatInPlace(&lt.msgs);
    result.msgs.concatInPlace(&rt.msgs);
    const c_type = try ops.unwrap(c, ct.type_key, Unwrap.all_decorative);
    const l_type = try ops.unwrap(c, lt.type_key, Unwrap.all_decorative);
    const r_type = try ops.unwrap(c, rt.type_key, Unwrap.all_decorative);
    const c_kind = keys.kindFromKey(c_type);
    if (ct.root.op == .stop or lt.root.op == .stop or rt.root.op == .stop) return;
    if (!kinds.isInteger(c_kind) and c_kind != .bool) try g.msg(result, expr.range, "Conditional term must be an integer or boolean type.");

    const c_value = try build.resolveToValue(c, g.a, ct.mode, ct.root, c_type);
    if (!try ops.match(c, l_type, r_type)) {
        const interp = try g.interpretTree(c_value);
        if (interp.code == .unknown_value) return g.msg(result, c_expr.range, interp.code.displayString());
        result.* = if (interp.value.int != 0) lt else rt;
        return;
    }
    var lv = try build.resolveToValue(c, g.a, lt.mode, lt.root, l_type);
    var rv = try build.resolveToValue(c, g.a, rt.mode, rt.root, r_type);
    lv = try build.convertHi(c, g.a, lv, l_type, l_type);
    rv = try build.convertHi(c, g.a, rv, l_type, r_type);
    result.root = try build.conditional(g.a, c_value, lv, rv);
    result.type_key = l_type;
    result.mode = .value;
}
