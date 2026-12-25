//! Member access and indexing: the generator that picks the access hook
//! of the left side's type (a lens's, or the default), and the default
//! hook (`.` on structures, unions, classes and enums, through pointers;
//! `[]` on pointers and arrays). Ported from the RAD Debugger's
//! `eval/eval_ir.c` (`E_TYPE_ACCESS_FUNCTION_DEF(default)`, and the member
//! access case of `e_push_irtree_and_type_from_expr`) at d33d0a49 (MIT;
//! Epic Games Tools).

const std = @import("std");
const core = @import("../core.zig");
const build = @import("builder.zig");
const gen = @import("gen.zig");
const expr_ = @import("../expr.zig");
const keys = @import("../types/keys.zig");
const kinds = @import("../types/kinds.zig");
const ops = @import("../types/ops.zig");
const cache = @import("../types/cache.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("../Ctx.zig");
const Expr = core.Expr;
const IrTreeAndType = core.IrTreeAndType;
const Unwrap = ops.Unwrap;
const Error = core.Error;

/// The member access and array index case: the left side tried without
/// auto hooks, then with them, each tree of its chain given to its type's
/// access hook; failing that, a chain of identifiers looked up as one
/// qualified name (`ns.Type.member`).
pub fn memberOrIndex(g: *gen.Gen, expr: *Expr, result: *IrTreeAndType) Error!void {
    const c = g.c;
    const lhs = expr.first;
    var autohooks: u2 = 0;
    while (autohooks < 2) : (autohooks += 1) {
        const lhs_try = try g.sub(gen.default_rule, autohooks == 0, true, lhs);
        var chain: ?*const IrTreeAndType = &lhs_try;
        while (chain) |link| : (chain = link.prev) {
            const lhs_type = try cache.typeFromKey(c, link.type_key);
            var access = lhs_type.access;
            var lens = lhs_type;
            var steps: usize = 0;
            while ((lens.kind == .lens or lens.kind == .set or lens.kind.isMeta()) and steps < 256) : (steps += 1) {
                if (lens.access) |f| {
                    access = f;
                    break;
                }
                lens = try cache.typeFromKey(c, lens.direct_type_key);
            }
            const f = access orelse &defaultAccess;
            const maybe = try f(c, g.a, g.parent, expr, link);
            if (!maybe.root.isNil()) {
                // the lenses the members or elements inherit
                var k = link.type_key;
                var steps2: usize = 0;
                while (keys.kindFromKey(k) == .lens and steps2 < 256) : (steps2 += 1) {
                    const lt = try cache.typeFromKey(c, k);
                    if ((lt.flags & core.TypeFlag.inherited_by_members != 0 and expr.kind == .member_access) or
                        (lt.flags & core.TypeFlag.inherited_by_elements != 0 and expr.kind == .array_index))
                    {
                        try g.inherited_lenses.insert(g.a, 0, k);
                    }
                    k = try ops.direct(c, k);
                }
                // the reference moves the left side's messages here and
                // then overwrites them with the access's result
                result.* = maybe;
                break;
            } else if (maybe.msgs.count != 0 and result.msgs.count == 0) {
                result.* = maybe;
            }
        }
        if (!result.root.isNil()) break;
    }

    if (!result.root.isNil()) return;
    var l = lhs;
    while (!l.isNil()) : (l = l.first) {
        if (l.kind != .member_access and l.kind != .leaf_identifier) return;
    }
    // the identifiers, outermost first, then the member's name
    var parts: std.ArrayList([]const u8) = .empty;
    try parts.append(g.a, lhs.next.string);
    l = lhs;
    while (!l.isNil()) : (l = l.first) {
        if (l.kind == .leaf_identifier) {
            try parts.insert(g.a, 0, l.string);
        } else if (l.kind == .member_access) {
            try parts.insert(g.a, 0, l.first.next.string);
        }
    }
    const leaf = try expr_.push(g.a, .leaf_identifier, .{});
    leaf.string = try std.mem.join(g.a, ".", parts.items);
    // the reference passes its auto hook setting for both settings here
    const maybe = try g.sub(gen.default_rule, g.disallow_autohooks, g.disallow_autohooks, leaf);
    if (!maybe.root.isNil()) result.* = maybe;
}

/// `E_TYPE_ACCESS_FUNCTION_DEF(default)`.
pub fn defaultAccess(c: *Ctx, a: Allocator, overridden: ?*const IrTreeAndType, expr: *Expr, lhs_irtree: *const IrTreeAndType) Error!IrTreeAndType {
    var result: IrTreeAndType = .{};
    switch (expr.kind) {
        .member_access => try memberAccess(c, a, expr, lhs_irtree, &result),
        .array_index => try arrayIndex(c, a, overridden, expr, lhs_irtree, &result),
        else => {},
    }
    return result;
}

fn memberAccess(c: *Ctx, a: Allocator, expr: *Expr, lhs_irtree: *const IrTreeAndType, result: *IrTreeAndType) Error!void {
    const exprl = expr.first;
    const exprr = exprl.next;
    var l = lhs_irtree.*;
    const l_restype = try ops.unwrap(c, l.type_key, Unwrap.all_decorative & ~Unwrap.enums);
    const l_restype_kind = keys.kindFromKey(l_restype);
    var check_type_key = l_restype;
    var check_type_kind = l_restype_kind;
    if (l_restype_kind == .ptr or l_restype_kind == .lref or l_restype_kind == .rref or l_restype_kind == .array) {
        check_type_key = try ops.unwrap(c, l.type_key, Unwrap.all);
        check_type_kind = keys.kindFromKey(check_type_key);
    }
    result.msgs.concatInPlace(&l.msgs);

    // the member, or else an enumerator (`E.A`, `E_A` or `EA`)
    var found = false;
    var r_type: core.TypeKey = .{};
    var r_value: u64 = 0;
    var is_constant = false;
    const member = try cache.memberFromName(c, check_type_key, exprr.string);
    if (member.kind != .null) {
        found = true;
        r_type = member.type_key;
        r_value = member.off;
    } else {
        const t = try cache.typeFromKey(c, check_type_key);
        const names = [_][]const u8{ exprr.string, try a.print("{s}_{s}", .{ t.name, exprr.string }), try a.print("{s}{s}", .{ t.name, exprr.string }) };
        for (names) |n| {
            const ev = try cache.enumValFromName(c, check_type_key, n);
            if (ev.name.len == 0) continue;
            found = true;
            r_type = check_type_key;
            r_value = ev.val;
            is_constant = true;
            break;
        }
    }

    if (exprr.kind != .leaf_identifier) return result.msgs.push(a, .malformed_input, exprl.range, "Expected member name.");
    if (!found) return result.msgs.pushPrint(a, .malformed_input, exprr.range, "Could not find a member named `{s}`.", .{exprr.string});
    if (l.root.isNil() or check_type_key.isZero()) return;
    if (check_type_kind != .@"struct" and check_type_kind != .class and check_type_kind != .@"union" and check_type_kind != .@"enum") {
        return result.msgs.push(a, .malformed_input, exprl.range, "Cannot perform member access on this type.");
    }

    var new_tree = l.root;
    var mode = l.mode;
    if (kinds.isPointerOrRef(l_restype_kind)) {
        new_tree = try build.resolveToValue(c, a, l.mode, new_tree, l_restype);
        if (l.mode != .null) mode = .offset;
    }
    if (mode == .value and !is_constant and !kinds.isPointerOrRef(l_restype_kind)) {
        // a member of a record that is no place but a value: read out of
        // it, where the reference adds the offset to the value
        new_tree = try valueRead(a, l.root, try build.constU(a, r_value), keys.byteSizeFromKey(c, r_type));
    } else if (r_value != 0 and !is_constant) {
        new_tree = try build.binaryOpU(a, .add, keys.byteSizeFromKey(c, r_type), new_tree, try build.constU(a, r_value));
    } else if (is_constant) {
        new_tree = try build.constU(a, r_value);
        mode = .value;
    }
    result.root = new_tree;
    result.type_key = r_type;
    result.mode = mode;
}

/// The `size` bytes at `offset` of the value `from`.
fn valueRead(a: Allocator, from: *core.IrNode, offset: *core.IrNode, size: u64) Allocator.Error!*core.IrNode {
    const out = try build.node(a, .value_read);
    out.value.int = size;
    build.pushChild(out, offset);
    build.pushChild(out, from);
    return out;
}

fn arrayIndex(c: *Ctx, a: Allocator, overridden: ?*const IrTreeAndType, expr: *Expr, lhs_irtree: *const IrTreeAndType, result: *IrTreeAndType) Error!void {
    const exprl = expr.first;
    const exprr = exprl.next;
    const l = lhs_irtree.*;
    var r = try gen.irtreeAndTypeFromExpr(c, a, overridden, gen.default_rule, false, true, exprr);
    result.msgs.concatInPlace(&r.msgs);
    const l_restype = try ops.unwrap(c, l.type_key, Unwrap.all_decorative);
    const r_restype = try ops.unwrap(c, r.type_key, Unwrap.all_decorative);
    const l_kind = keys.kindFromKey(l_restype);
    const r_kind = keys.kindFromKey(r_restype);
    const direct_type = try ops.unwrap(c, l_restype, Unwrap.all & ~(Unwrap.enums | Unwrap.aliases));
    const direct_size = keys.byteSizeFromKey(c, direct_type);

    if (r.root.op == .stop) return;
    if (l_kind != .ptr and l_kind != .array and l_kind != .lref and l_kind != .rref) return result.msgs.push(a, .malformed_input, exprl.range, "Cannot index into this type.");
    if (!kinds.isInteger(r_kind)) return result.msgs.push(a, .malformed_input, exprr.range, "Cannot index with this type.");
    if (l_kind == .ptr and direct_size == 0) return result.msgs.push(a, .malformed_input, exprr.range, "Cannot index into pointers of zero-sized types.");
    if (l_kind == .array and direct_size == 0) return result.msgs.push(a, .malformed_input, exprr.range, "Cannot index into arrays of zero-sized types.");

    var offset_tree = try build.resolveToValue(c, a, r.mode, r.root, r_restype);
    if (direct_size > 1) offset_tree = try build.binaryOpU(a, .mul, 8, offset_tree, try build.constU(a, direct_size));
    var new_tree: *core.IrNode = core.irnode_nil;
    var mode = l.mode;
    if (l.mode == .value and l_kind == .array) {
        // an array value: read the element out of the value
        new_tree = try valueRead(a, l.root, offset_tree, direct_size);
    } else {
        var base_tree = l.root;
        if (kinds.isPointerOrRef(l_kind) and l.mode != .value) base_tree = try build.resolveToValue(c, a, l.mode, base_tree, l_restype);
        new_tree = try build.binaryOpU(a, .add, 8, offset_tree, base_tree);
        if (mode != .null) mode = .offset;
    }
    result.root = new_tree;
    result.type_key = direct_type;
    result.mode = mode;
}
