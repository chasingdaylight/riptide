//! The `list` lens: a linked list's nodes, followed through the member
//! that links each to the next, seen as an array. Ported from the RAD
//! Debugger's `eval/eval_types.c` ("(Built-In Type Hooks) `list` lens") at
//! d33d0a49 (MIT; Epic Games Tools). The reference gathers the nodes'
//! addresses in its asynchronous artifact cache, through the engine's
//! process reads; here they are gathered when the IR is made, through the
//! context's space reads.

const std = @import("std");
const core = @import("../core.zig");
const keys = @import("keys.zig");
const cache = @import("cache.zig");
const kinds = @import("kinds.zig");
const ops = @import("ops.zig");
const build = @import("../ir/builder.zig");
const lower = @import("../ir/lower.zig");
const gen = @import("../ir/gen.zig");
const interpret = @import("../interpret.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("../Ctx.zig");
const Error = core.Error;
const Expr = core.Expr;
const IrTreeAndType = core.IrTreeAndType;
const Member = core.Member;

/// `E_ListIRExt`: the address of each node.
const ListExt = struct { offs: []const u64 };

/// The member of `node_key` that links to the next node: the one the
/// lens's first argument names, else `next`, else `prev`, else the first
/// pointer to the node's own type.
fn linkMember(c: *Ctx, t: *const core.Type, node_key: core.TypeKey) Error!Member {
    var m: Member = .{};
    if (t.args) |args| {
        if (t.count > 0 and args.len > 0 and args[0].kind == .leaf_identifier) m = try cache.memberFromName(c, node_key, args[0].string);
    }
    if (m.kind == .null) m = try cache.memberFromName(c, node_key, "next");
    if (m.kind == .null) m = try cache.memberFromName(c, node_key, "prev");
    if (m.kind == .null) {
        const node_type = try cache.typeFromKey(c, node_key);
        for (node_type.members orelse &.{}) |candidate| {
            if (candidate.kind != .data_field) continue;
            const undecorated = try ops.unwrap(c, candidate.type_key, ops.Unwrap.all_decorative);
            const ptee = try ops.unwrap(c, undecorated, ops.Unwrap.all);
            if (keys.kindFromKey(undecorated) == .ptr and try ops.match(c, ptee, node_key)) return candidate;
        }
    }
    return m;
}

/// `e_list_gather_artifact_create`: the nodes from `base_off`, until a null
/// link, a node met before, or a read that fails.
fn gather(c: *Ctx, a: Allocator, space: core.Space, base_off: u64, link_off: u64, link_size: u64) Error![]const u64 {
    var offs: std.ArrayList(u64) = .empty;
    var seen: std.AutoHashMapUnmanaged(u64, void) = .empty;
    defer seen.deinit(c.gpa);
    var off = base_off;
    while (off != 0 and !seen.contains(off)) {
        try offs.append(a, off);
        try seen.put(c.gpa, off, {});
        var next: [8]u8 = @splat(0);
        const size: usize = @intCast(@min(link_size, next.len));
        if (!c.spaceRead(space, next[0..size], null, .{ .min = off +| link_off, .max = off +| link_off +| size })) break;
        off = std.mem.readInt(u64, &next, .little);
    }
    return offs.items;
}

/// `E_TYPE_IREXT_FUNCTION_DEF(list)`.
pub fn irext(c: *Ctx, a: Allocator, expr: *Expr, irtree: *const IrTreeAndType) Error!core.IrExt {
    _ = expr;
    const t = try cache.typeFromKey(c, irtree.type_key);
    const node_key = try ops.unwrap(c, irtree.type_key, ops.Unwrap.all);
    const link = try linkMember(c, t, node_key);
    if (link.kind != .data_field) return .{};
    // a first node that has no place has no address either
    const kind = keys.kindFromKey(try ops.unwrap(c, irtree.type_key, ops.Unwrap.all_decorative));
    if (irtree.mode == .value and !kinds.isPointerOrRef(kind)) return .{};
    var scratch: std.heap.ArenaAllocator = .init(c.gpa);
    defer scratch.deinit();
    const oplist = try lower.fromIrtree(c, scratch.allocator(), irtree.root);
    const bytecode = try lower.bytecodeFromOplist(scratch.allocator(), &oplist);
    const base = try interpret.interpretNumber(c, bytecode);
    if (base.code == .unknown_value) return .{};
    const ext = try a.create(ListExt);
    ext.offs = try gather(c, a, base.space, base.value.int, link.off, keys.byteSizeFromKey(c, link.type_key));
    return .{ .user_data = ext };
}

/// `E_TYPE_EXPAND_INFO_FUNCTION_DEF(list)`: one row per node.
pub fn expandInfo(c: *Ctx, a: Allocator, eval: core.Eval, filter: []const u8) Error!core.TypeExpandInfo {
    _ = .{ c, a, filter };
    const ext: *const ListExt = @ptrCast(@alignCast(eval.irtree.user_data orelse return .{}));
    return .{ .expr_count = ext.offs.len };
}

/// `E_TYPE_ACCESS_FUNCTION_DEF(list)`: `x[i]` is node `i`.
pub fn access(c: *Ctx, a: Allocator, overridden: ?*const IrTreeAndType, expr: *Expr, lhs_irtree: *const IrTreeAndType) Error!IrTreeAndType {
    var result: IrTreeAndType = .{};
    const ext: *const ListExt = @ptrCast(@alignCast(lhs_irtree.user_data orelse return result));
    if (expr.kind != .array_index) return result;
    var scratch: std.heap.ArenaAllocator = .init(c.gpa);
    defer scratch.deinit();
    const rhs = try gen.irtreeAndTypeFromExpr(c, scratch.allocator(), overridden, gen.default_rule, false, false, expr.last);
    const rhs_oplist = try lower.fromIrtree(c, scratch.allocator(), rhs.root);
    const rhs_bytecode = try lower.bytecodeFromOplist(scratch.allocator(), &rhs_oplist);
    const idx = (try interpret.interpret(c, rhs_bytecode)).value.int;
    const off: u64 = if (idx < ext.offs.len) ext.offs[@intCast(idx)] else 0;
    result.root = try build.constU(a, off);
    result.type_key = try ops.unwrap(c, lhs_irtree.type_key, ops.Unwrap.all_decorative);
    result.mode = .offset;
    return result;
}
