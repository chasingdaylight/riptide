//! The `slice` lens: a struct of a base pointer and a count (or of two
//! pointers) seen as the array they describe. Ported from the RAD
//! Debugger's `eval/eval_types.c` ("(Built-In Type Hooks) `slice` lens")
//! at d33d0a49 (MIT; Epic Games Tools).

const std = @import("std");
const core = @import("../core.zig");
const keys = @import("keys.zig");
const kinds = @import("kinds.zig");
const cache = @import("cache.zig");
const ops = @import("ops.zig");
const bundles = @import("../bundles.zig");
const build = @import("../ir/builder.zig");
const lower = @import("../ir/lower.zig");
const gen = @import("../ir/gen.zig");
const gen_access = @import("../ir/gen_access.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("../Ctx.zig");
const Error = core.Error;
const Eval = core.Eval;
const Expr = core.Expr;
const IrTreeAndType = core.IrTreeAndType;
const Member = core.Member;

/// `E_SliceIRExt`: the members that say where the elements are and how
/// many there are.
const SliceExt = struct {
    base_ptr: ?Member = null,
    opl_ptr: ?Member = null,
    count: ?Member = null,
};

/// `E_TYPE_IREXT_FUNCTION_DEF(slice)`: the first integer member is the
/// count, the first pointer the base, a second pointer the end.
pub fn irext(c: *Ctx, a: Allocator, expr: *Expr, irtree: *const IrTreeAndType) Error!core.IrExt {
    _ = expr;
    const ext = try a.create(SliceExt);
    ext.* = .{};
    const struct_key = try ops.unwrap(c, irtree.type_key, ops.Unwrap.all);
    const kind = keys.kindFromKey(struct_key);
    if (kind == .@"struct" or kind == .class) {
        for (try cache.dataMembers(c, struct_key)) |m| {
            const member_kind = keys.kindFromKey(try ops.unwrap(c, m.type_key, ops.Unwrap.all_decorative));
            if (ext.count == null and kinds.isInteger(member_kind)) ext.count = m;
            if (ext.base_ptr == null and kinds.isPointerOrRef(member_kind)) {
                ext.base_ptr = m;
            } else if (ext.base_ptr != null and ext.opl_ptr == null and kinds.isPointerOrRef(member_kind)) {
                ext.opl_ptr = m;
            }
            if (ext.count != null and ext.base_ptr != null) break;
            if (ext.base_ptr != null and ext.opl_ptr != null) break;
        }
    }
    return .{ .user_data = ext };
}

/// `E_TYPE_ACCESS_FUNCTION_DEF(slice)`: `x[i]` is the base pointer's
/// element `i`; everything else is the default access.
pub fn access(c: *Ctx, a: Allocator, overridden: ?*const IrTreeAndType, expr: *Expr, lhs_irtree: *const IrTreeAndType) Error!IrTreeAndType {
    if (expr.kind != .array_index) return gen_access.defaultAccess(c, a, overridden, expr, lhs_irtree);
    var result: IrTreeAndType = .{};
    const ext: *const SliceExt = @ptrCast(@alignCast(lhs_irtree.user_data orelse return result));
    const base_ptr = ext.base_ptr orelse return result;
    const addr_size = keys.byteSizeFromKey(c, base_ptr.type_key);

    // the struct's base
    var scratch: std.heap.ArenaAllocator = .init(c.gpa);
    defer scratch.deinit();
    const lhs_oplist = try lower.fromIrtree(c, scratch.allocator(), lhs_irtree.root);
    const lhs_bytecode = try lower.bytecodeFromOplist(a, &lhs_oplist);
    var struct_base = try build.bytecodeNoCopy(a, lhs_bytecode);
    const lhs_kind = keys.kindFromKey(try ops.unwrap(c, lhs_irtree.type_key, ops.Unwrap.all_decorative));
    if (kinds.isPointerOrRef(lhs_kind)) {
        struct_base = try build.resolveToValue(c, a, lhs_irtree.mode, lhs_irtree.root, lhs_irtree.type_key);
    }

    // the base pointer's value
    var base_ptr_tree = struct_base;
    if (lhs_irtree.mode == .value and !kinds.isPointerOrRef(lhs_kind)) {
        // out of a slice that has no place, where the reference reads
        // memory at its value
        base_ptr_tree = try build.valueRead(a, struct_base, try build.constU(a, base_ptr.off), addr_size);
    } else {
        if (base_ptr.off != 0) base_ptr_tree = try build.binaryOpU(a, .add, addr_size, struct_base, try build.constU(a, base_ptr.off));
        base_ptr_tree = try build.memReadType(c, a, base_ptr_tree, base_ptr.type_key);
    }

    // plus the index times the element's size
    const idx_irtree = try gen.irtreeAndTypeFromExpr(c, a, null, gen.default_rule, false, true, expr.first.next);
    const idx_root = try build.resolveToValue(c, a, idx_irtree.mode, idx_irtree.root, idx_irtree.type_key);
    const element_key = try ops.unwrap(c, base_ptr.type_key, ops.Unwrap.all);
    const off_root = try build.binaryOpU(a, .mul, addr_size, idx_root, try build.constU(a, keys.byteSizeFromKey(c, element_key)));

    result.root = try build.binaryOpU(a, .add, addr_size, base_ptr_tree, off_root);
    result.type_key = element_key;
    result.mode = .offset;
    return result;
}

/// `E_TYPE_EXPAND_INFO_FUNCTION_DEF(slice)`: the count member's value, or
/// the distance between the two pointers.
pub fn expandInfo(c: *Ctx, a: Allocator, eval: Eval, filter: []const u8) Error!core.TypeExpandInfo {
    _ = filter;
    const ext: *const SliceExt = @ptrCast(@alignCast(eval.irtree.user_data orelse return .{}));
    var count: u64 = 0;
    if (ext.count) |m| {
        const text = try std.fmt.allocPrint(a, "$.{s}", .{m.name});
        count = (try bundles.valueEvalFromEval(c, try bundles.evalWrap(c, eval, text))).value.int;
    } else if (ext.opl_ptr) |opl| {
        if (ext.base_ptr) |base| {
            const text = try std.fmt.allocPrint(a, "raw($.{s}) - raw($.{s})", .{ opl.name, base.name });
            count = (try bundles.valueEvalFromEval(c, try bundles.evalWrap(c, eval, text))).value.int;
        }
    }
    return .{ .expr_count = count };
}
