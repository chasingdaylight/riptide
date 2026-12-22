//! Calls: a type called as a cast, a member called as a call with the
//! left side first (`bin(2).digits(4)`), and a lens called on its first
//! argument, the rest kept as the lens's arguments (`raw` strips the
//! lenses and hooks). Ported from the RAD Debugger's `eval/eval_ir.c`
//! (the call case of `e_push_irtree_and_type_from_expr`) at d33d0a49
//! (MIT; Epic Games Tools).
// cspell:ignore irext irtree

const std = @import("std");
const rstd = @import("rstd");
const core = @import("../core.zig");
const build = @import("build.zig");
const gen = @import("gen.zig");
const expr_ = @import("../expr.zig");
const keys = @import("../types/keys.zig");
const kinds = @import("../types/kinds.zig");
const ops = @import("../types/ops.zig");
const cache = @import("../types/cache.zig");

const Expr = core.Expr;
const IrTreeAndType = core.IrTreeAndType;
const Unwrap = ops.Unwrap;
const Error = core.Error;
const rdi_eval = rstd.rdi.eval;

/// The `call` case. A `raw` call sets the generation's
/// `disallow_autohooks`, which the driver keeps for the rest of it.
pub fn call(g: *gen.Gen, expr: *Expr, result: *IrTreeAndType) Error!void {
    const c = g.c;
    var strip_lenses = false;
    const lhs = expr.first;
    var lhs_tree = try g.sub(gen.callable_rule, g.disallow_autohooks, true, lhs);
    result.msgs.concatInPlace(&lhs_tree.msgs);
    const lhs_type = try cache.typeFromKey(c, lhs_tree.type_key);
    const lhs_is_type = lhs_type != &core.Type.nil;

    if (lhs_tree.mode == .null and lhs_is_type and lhs_type.kind != .lens and lhs_type.kind != .lens_spec) {
        try castCall(g, expr, lhs_tree, result);
    } else if (lhs.kind == .member_access and !lhs.first.next.isNil()) {
        const callee = try expr_.ref(g.a, lhs.first.next);
        const first_arg = try expr_.ref(g.a, lhs.first);
        const new_call = try expr_.push(g.a, .call, .{});
        expr_.pushChild(new_call, callee);
        expr_.pushChild(new_call, first_arg);
        var arg = lhs.next;
        while (!arg.isNil()) : (arg = arg.next) expr_.pushChild(new_call, try expr_.copy(g.a, arg));
        if (std.mem.eql(u8, callee.ref.string, "raw")) {
            strip_lenses = true;
            g.disallow_autohooks = true;
        }
        // the left side's messages are dropped: this path is taken only
        // where that member access failed
        result.* = try g.sub(gen.default_rule, g.disallow_autohooks, true, new_call);
    } else if (lhs_type.kind == .lens_spec) {
        if (std.mem.eql(u8, lhs_type.name, "raw")) {
            strip_lenses = true;
            g.disallow_autohooks = true;
        }
        result.* = try g.sub(gen.default_rule, g.disallow_autohooks, true, lhs.next);
        if (!strip_lenses) {
            var args: std.ArrayList(*Expr) = .empty;
            var arg = lhs.next.next;
            while (!arg.isNil()) : (arg = arg.next) try args.append(g.a, arg);
            result.type_key = try keys.cons(c, .{
                .kind = .lens,
                .flags = lhs_type.flags,
                .count = args.items.len,
                .args = args.items,
                .direct_key = result.type_key,
                .name = lhs_type.name,
                .irext = lhs_type.irext,
                .access = lhs_type.access,
                .expand = lhs_type.expand,
            });
        }
    } else {
        try result.msgs.push(g.a, .interpretation_error, expr.range, "Calling this type is not supported.");
    }

    if (strip_lenses) {
        // back to the tree the first hook was over, keeping this one's messages
        if (g.overridden) |over| {
            const existing = result.msgs;
            var it: ?*const IrTreeAndType = over;
            while (it) |prev| : (it = prev.prev) result.* = prev.*;
            var overridden_msgs = try result.msgs.copy(g.a);
            result.msgs = existing;
            result.msgs.concatInPlace(&overridden_msgs);
        }
        result.type_key = try ops.unwrap(c, result.type_key, Unwrap.lenses | Unwrap.meta);
    }
}

/// A type called on a value, as a cast; a signed integer type over an
/// unsigned one is also truncated (sign-extended).
fn castCall(g: *gen.Gen, expr: *Expr, lhs_tree: IrTreeAndType, result: *IrTreeAndType) Error!void {
    const c = g.c;
    var casted = try g.subDefault(expr.first.next);
    result.msgs.concatInPlace(&casted.msgs);
    const cast_type = lhs_tree.type_key;
    const cast_kind = keys.kindFromKey(cast_type);
    const cast_unwrapped_kind = keys.kindFromKey(try ops.unwrap(c, cast_type, Unwrap.all_decorative));
    const cast_size = keys.byteSizeFromKey(c, cast_type);
    const casted_type = casted.type_key;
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
    if (cast_size < casted_size and kinds.isInteger(cast_unwrapped_kind)) new_tree = try build.trunc(c, g.a, in_tree, cast_type);
    if (kinds.isSigned(cast_unwrapped_kind) and kinds.isInteger(casted_unwrapped_kind) and !kinds.isSigned(casted_unwrapped_kind)) {
        new_tree = try build.trunc(c, g.a, in_tree, cast_type);
    }
    result.root = new_tree;
    result.type_key = cast_type;
    result.mode = .value;
}
