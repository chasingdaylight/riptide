//! The `links` and `tree` lenses (#875): the elements of a container kept in
//! linked nodes, seen as an array, for the views of the C++ libraries'.
//! `links(first, next, value, count)` follows a member from node to node, and
//! `tree(root, left, right, value, count)` walks a binary tree in its order.
//! `next`, `left`, `right` and `value` name members of the node that the
//! first argument points to; an element is the node's `value`, or with
//! `cast(T)value` a `T` where that member is. Beside the reference's `list`
//! lens (`lens_list.zig`), whose elements are the nodes. Without `count` it is
//! all that the links lead to. A row after the last element says what is
//! missing and why (#914).

const std = @import("std");
const core = @import("../core.zig");
const keys = @import("keys.zig");
const cache = @import("cache.zig");
const expand = @import("expand.zig");
const kinds = @import("kinds.zig");
const ops = @import("ops.zig");
const build = @import("../ir/builder.zig");
const lower = @import("../ir/lower.zig");
const gen = @import("../ir/gen.zig");
const gen_access = @import("../ir/gen_access.zig");
const interpret = @import("../interpret.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("../Ctx.zig");
const Error = core.Error;
const Expr = core.Expr;
const IrTreeAndType = core.IrTreeAndType;
const Member = core.Member;

/// The most nodes followed; a longer container shows its first.
const max_nodes = 1 << 14;

/// Why a walk went no further.
pub const End = enum { whole, limit, circle, back_at_first, unreadable, unread };

/// What a walk gave: where each element is.
pub const Found = struct {
    offs: []const u64 = &.{},
    end: End = .whole,
};

const Ext = struct {
    found: Found,
    element: core.TypeKey,
    /// Which argument is the count.
    count_arg: usize,
};

/// The nodes met, and how they are read.
const Walk = struct {
    c: *Ctx,
    a: Allocator,
    space: core.Space,
    addr_size: usize,
    offs: std.ArrayList(u64) = .empty,
    seen: std.AutoHashMapUnmanaged(u64, void) = .empty,
    end: End = .whole,

    /// The address in the member at `off` of `node`; 0 where it cannot be read.
    fn link(w: *Walk, node: u64, off: u64) u64 {
        var bytes: [8]u8 = @splat(0);
        const at = node +| off;
        if (!w.c.spaceRead(w.space, bytes[0..w.addr_size], null, .{ .min = at, .max = at +| w.addr_size })) {
            // a page the engine is still to read
            var info: core.SpaceRangeInfo = .{};
            const later = w.c.spaceRead(w.space, bytes[0..w.addr_size], &info, .{ .min = at, .max = at +| w.addr_size }) and info.flags & core.SpaceRangeFlag.stale != 0;
            w.end = if (later) .unread else .unreadable;
            return 0;
        }
        return std.mem.readInt(u64, &bytes, .little);
    }

    /// Whether `node` is one that was not met before.
    fn isNew(w: *Walk, node: u64) Error!bool {
        if (node == 0) return false;
        if (!(try w.seen.getOrPut(w.a, node)).found_existing) return true;
        w.end = .circle;
        return false;
    }

    fn chain(w: *Walk, first: u64, next_off: u64, value_off: u64) Error!void {
        var node = first;
        while (try w.isNew(node)) : (node = w.link(node, next_off)) {
            if (w.offs.items.len == max_nodes) {
                w.end = .limit;
                return;
            }
            try w.offs.append(w.a, node +| value_off);
        }
        if (w.end == .circle and node == first) w.end = .back_at_first;
    }

    fn inOrder(w: *Walk, root: u64, left_off: u64, right_off: u64, value_off: u64) Error!void {
        var above: std.ArrayList(u64) = .empty;
        var node = root;
        while (true) {
            while (try w.isNew(node)) : (node = w.link(node, left_off)) {
                if (w.offs.items.len + above.items.len == max_nodes) {
                    // those above come after nodes not met yet
                    w.end = .limit;
                    return;
                }
                try above.append(w.a, node);
            }
            const n = above.pop() orelse return;
            try w.offs.append(w.a, n +| value_off);
            node = w.link(n, right_off);
        }
    }
};

/// The members of `node` that the lens's first `out.len` arguments name,
/// the type of one in a cast being the cast's.
fn named(c: *Ctx, a: Allocator, t: *const core.Type, node: core.TypeKey, out: []Member) Error!bool {
    const args = t.args orelse return false;
    if (args.len < out.len) return false;
    for (args[0..out.len], out) |arg, *m| {
        const name = if (arg.kind == .cast) arg.first.next else arg;
        if (name.kind != .leaf_identifier) return false;
        m.* = try cache.memberFromName(c, node, name.string);
        if (m.kind != .data_field) return false;
        if (arg.kind != .cast) continue;
        m.type_key = (try gen.irtreeAndTypeFromExpr(c, a, null, gen.default_rule, true, true, arg.first)).type_key;
        if (m.type_key.isZero()) return false;
    }
    return true;
}

fn gather(c: *Ctx, a: Allocator, irtree: *const IrTreeAndType, comptime links: usize) Error!core.IrExt {
    const t = try cache.typeFromKey(c, irtree.type_key);
    const node_key = try ops.unwrap(c, irtree.type_key, ops.Unwrap.all);
    const ptr_key = try ops.unwrap(c, irtree.type_key, ops.Unwrap.all_decorative);
    if (!kinds.isPointerOrRef(keys.kindFromKey(ptr_key))) return .{};
    var members: [links + 1]Member = undefined;
    var scratch: std.heap.ArenaAllocator = .init(c.gpa);
    defer scratch.deinit();
    const sa = scratch.allocator();
    if (!try named(c, sa, t, node_key, &members)) return .{};
    const value = members[links];

    const root = try build.resolveToValue(c, sa, irtree.mode, irtree.root, irtree.type_key);
    const base = try interpret.interpretNumber(c, try lower.bytecodeFromOplist(sa, &try lower.fromIrtree(c, sa, root)));
    if (base.code == .unknown_value) return .{};
    const walk = try c.walks.getOrPut(c.arena(), .{
        .space = base.space,
        .gen = c.spaceGen(base.space),
        .first = base.value.int,
        .links = .{ members[0].off, if (links == 2) members[1].off else null },
        .value = value.off,
    });
    if (!walk.found_existing) {
        walk.value_ptr.* = .{};
        var w: Walk = .{ .c = c, .a = sa, .space = base.space, .addr_size = @intCast(@min(8, keys.byteSizeFromKey(c, ptr_key))) };
        if (links == 1) {
            try w.chain(base.value.int, members[0].off, value.off);
        } else {
            try w.inOrder(base.value.int, members[0].off, members[1].off, value.off);
        }
        walk.value_ptr.* = .{ .offs = try c.arena().dupe(u64, w.offs.items), .end = w.end };
    }
    const ext = try a.create(Ext);
    ext.* = .{ .found = walk.value_ptr.*, .element = value.type_key, .count_arg = links + 1 };
    return .{ .user_data = ext };
}

pub fn linksIrext(c: *Ctx, a: Allocator, expr: *Expr, irtree: *const IrTreeAndType) Error!core.IrExt {
    _ = expr;
    return gather(c, a, irtree, 1);
}

pub fn treeIrext(c: *Ctx, a: Allocator, expr: *Expr, irtree: *const IrTreeAndType) Error!core.IrExt {
    _ = expr;
    return gather(c, a, irtree, 2);
}

/// How many elements an expansion shows, and the text of the row after them.
const Shown = struct { count: u64, note: []const u8 };

/// One row per element: as many as the count says, of those found; and one
/// that says what is not there.
pub fn expandInfo(c: *Ctx, a: Allocator, eval: core.Eval, filter: []const u8) Error!core.TypeExpandInfo {
    _ = filter;
    const ext: *const Ext = @ptrCast(@alignCast(eval.irtree.user_data orelse return .{}));
    const args = (try cache.typeFromKey(c, eval.irtree.type_key)).args orelse return .{};
    const found: u64 = ext.found.offs.len;
    const count: ?u64 = if (args.len > ext.count_arg) try expand.argValue(c, eval, args[ext.count_arg]) else null;
    const shown = try a.create(Shown);
    shown.* = .{ .count = @min(found, count orelse found), .note = try noteOf(a, ext.found, count) };
    return .{ .user_data = shown, .expr_count = shown.count + @intFromBool(shown.note.len != 0) };
}

/// What to say of the elements that are not shown, of a container that says
/// it has `count`; empty where none are missing.
fn noteOf(a: Allocator, found: Found, count: ?u64) Allocator.Error![]const u8 {
    const why = switch (found.end) {
        .whole => ": the links lead to no more",
        .limit => "",
        .circle => ": the links lead back to one of them",
        .back_at_first => ": the links lead back to the first",
        .unreadable => ": the link to the next cannot be read",
        .unread => ": the rest is being read",
    };
    const n = try grouped(a, found.offs.len);
    if (count) |of| return if (found.offs.len >= of) "" else a.print("{s} of {s} shown{s}", .{ n, try grouped(a, of), why });
    return switch (found.end) {
        // a ring's links end so
        .whole, .back_at_first => "",
        .limit => a.print("{s} shown, and there are more", .{n}),
        .circle, .unreadable, .unread => a.print("{s} shown{s}", .{ n, why }),
    };
}

/// `n` with a comma before each three digits.
fn grouped(a: Allocator, n: u64) Allocator.Error![]const u8 {
    const digits = try a.print("{d}", .{n});
    const out = try a.alloc(u8, digits.len + (digits.len - 1) / 3);
    var at: usize = 0;
    for (digits, 0..) |d, i| {
        if (i != 0 and (digits.len - i) % 3 == 0) {
            out[at] = ',';
            at += 1;
        }
        out[at] = d;
        at += 1;
    }
    return out;
}

/// `$[i]` for each element, and the note after them.
pub fn expandRange(c: *Ctx, a: Allocator, user_data: ?*anyopaque, eval: core.Eval, filter: []const u8, idx_range: core.Range, out: []core.Eval) Error!void {
    const shown: *const Shown = @ptrCast(@alignCast(user_data orelse return));
    const elements = idx_range.intersect(.{ .max = shown.count });
    if (elements.len() != 0) try expand.indexRange(c, a, null, eval, filter, elements, out[@intCast(elements.min - idx_range.min)..]);
    if (shown.note.len != 0 and idx_range.min <= shown.count and shown.count < idx_range.max) {
        out[@intCast(shown.count - idx_range.min)].note = shown.note;
    }
}

/// `x[i]` is element `i`; everything else is the default access.
pub fn access(c: *Ctx, a: Allocator, overridden: ?*const IrTreeAndType, expr: *Expr, lhs_irtree: *const IrTreeAndType) Error!IrTreeAndType {
    if (expr.kind != .array_index) return gen_access.defaultAccess(c, a, overridden, expr, lhs_irtree);
    var result: IrTreeAndType = .{};
    const ext: *const Ext = @ptrCast(@alignCast(lhs_irtree.user_data orelse return result));
    var scratch: std.heap.ArenaAllocator = .init(c.gpa);
    defer scratch.deinit();
    const sa = scratch.allocator();
    const rhs = try gen.irtreeAndTypeFromExpr(c, sa, overridden, gen.default_rule, false, false, expr.last);
    const rhs_root = try build.resolveToValue(c, sa, rhs.mode, rhs.root, rhs.type_key);
    const idx = (try interpret.interpret(c, try lower.bytecodeFromOplist(sa, &try lower.fromIrtree(c, sa, rhs_root)))).value.int;
    if (idx >= ext.found.offs.len) return result;
    result.root = try build.constU(a, ext.found.offs[@intCast(idx)]);
    result.type_key = ext.element;
    result.mode = .offset;
    return result;
}
