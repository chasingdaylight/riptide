//! The collections of a debug adapter's values (#261), in place of the
//! engine's where an adapter debugs: `locals`, `registers` and `watches`
//! list the selected frame's variables, its registers and the project's
//! watches as the adapter gives them (`debug.dap.Values`), each row
//! `dap[ID]`, its entry: its text in the `meta_dap` space, read as the
//! debugger's own text, expanding into its children as they come. The
//! watch rows are those of `collections.zig`, with its new row last.

const std = @import("std");
const rstd = @import("rstd");
const debug = @import("../../debug/__root__.zig");
const eval = @import("../../debug/eval/__root__.zig");
const collections = @import("collections.zig");
const entity_sets = @import("entity_sets.zig");
const Evaluator = @import("Evaluator.zig");

const Allocator = std.mem.Allocator;
const core = eval.core;
const build = eval.ir.build;
const keys = eval.types.keys;
const Error = core.Error;
const IrTreeAndType = core.IrTreeAndType;
const Values = debug.dap.Values;
const fuzzy = rstd.rgl.drawlist.fuzzy;

/// The collections, and `dap`, as macros of `macro_map`.
pub fn insert(c: *eval.Ctx, a: Allocator, macro_map: *eval.maps.ExprMap) Error!void {
    const Info = struct { name: []const u8, flags: core.TypeFlags = 0, expand: core.TypeExpandRule };
    const table = [_]Info{
        .{ .name = "dap", .expand = .{} },
        .{ .name = "locals", .expand = .{ .info = &localsInfo, .range = &idsRange } },
        .{ .name = "registers", .expand = .{ .info = &registersInfo, .range = &idsRange } },
        .{
            .name = "watches",
            .flags = core.TypeFlag.editable_children | core.TypeFlag.stub_single_line_expansion,
            .expand = .{ .info = &watchesInfo, .range = &watchesRange, .id_from_num = &collections.watchesIdFromNum, .num_from_id = &collections.watchesNumFromId },
        },
    };
    for (table) |t| {
        const e = try eval.expr.push(a, .leaf_offset, .{});
        e.type_key = try keys.cons(c, .{ .kind = .set, .flags = t.flags, .name = t.name, .access = if (t.expand.info == null) &dapAccess else null, .expand = t.expand });
        e.space = .make(Evaluator.space_kind.meta_query);
        try macro_map.insert(a, t.name, e);
    }
}

fn valuesOf(c: *const eval.Ctx) ?*Values {
    const ev = Evaluator.fromCtx(c) orelse return null;
    return ev.input.dap;
}

fn spaceOf(id: Values.Id) core.Space {
    return .{ .kind = Evaluator.space_kind.meta_dap, .u64s = .{ id, 0, 0 } };
}

/// The entry an evaluation in the `meta_dap` space is of.
pub fn entryOf(c: *const eval.Ctx, e: core.Eval) ?*const Values.Entry {
    if (e.space.kind != Evaluator.space_kind.meta_dap) return null;
    const v = valuesOf(c) orelse return null;
    return v.get(@intCast(e.space.u64s[0]));
}

/// Whether the adapter can give `e` another value.
pub fn canSet(c: *const eval.Ctx, e: *const Values.Entry) bool {
    const v = valuesOf(c) orelse return false;
    return v.canSet(e);
}

/// `dap[ID]`: the entry, as its text, expanding into its children.
fn dapAccess(c: *eval.Ctx, a: Allocator, overridden: ?*const IrTreeAndType, expr: *core.Expr, lhs: *const IrTreeAndType) Error!IrTreeAndType {
    _ = .{ overridden, lhs };
    var result: IrTreeAndType = .{};
    if (expr.kind != .array_index) return result;
    const v = valuesOf(c) orelse return result;
    const n = (try eval.bundles.valueEvalFromEval(c, try eval.bundles.evalFromExpr(c, expr.first.next))).value.int;
    if (n >= v.entries.items.len) return result;
    const id: Values.Id = @intCast(n);
    const entry = v.entries.items[id];
    result.root = try build.setSpace(a, spaceOf(id), try build.constU(a, 0));
    result.type_key = try keys.cons(c, .{
        .kind = .array,
        .name = "dap_value",
        .direct_key = keys.basic(.uchar8),
        .count = entry.value.len,
        .flags = entity_sets.textFlags(.string),
        .expand = .{ .info = &childrenInfo, .range = &idsRange },
    });
    result.mode = .offset;
    return result;
}

/// The entries an expansion lists.
const Accel = struct { ids: []const Values.Id };

fn accelOf(a: Allocator, v: *const Values, ids: []const Values.Id, filter: []const u8) Error!core.TypeExpandInfo {
    var kept: std.ArrayList(Values.Id) = .empty;
    var scratch: std.heap.ArenaAllocator = .init(a);
    defer scratch.deinit();
    for (ids) |id| {
        const e = v.get(id) orelse continue;
        if (filter.len != 0 and !(try fuzzy.find(scratch.allocator(), filter, e.name)).all()) continue;
        try kept.append(a, id);
    }
    const accel = try a.create(Accel);
    accel.* = .{ .ids = kept.items };
    return .{ .user_data = accel, .expr_count = kept.items.len };
}

/// An entry's children: those had, asked for where they are not.
fn childrenInfo(c: *eval.Ctx, a: Allocator, e: core.Eval, filter: []const u8) Error!core.TypeExpandInfo {
    const v = valuesOf(c) orelse return .{};
    if (e.space.kind != Evaluator.space_kind.meta_dap) return .{};
    const kids = try v.childrenOf(@intCast(e.space.u64s[0]));
    return accelOf(a, v, kids, filter);
}

fn localsInfo(c: *eval.Ctx, a: Allocator, e: core.Eval, filter: []const u8) Error!core.TypeExpandInfo {
    _ = e;
    const v = valuesOf(c) orelse return .{};
    return accelOf(a, v, v.locals orelse &.{}, filter);
}

fn registersInfo(c: *eval.Ctx, a: Allocator, e: core.Eval, filter: []const u8) Error!core.TypeExpandInfo {
    _ = e;
    const v = valuesOf(c) orelse return .{};
    return accelOf(a, v, v.registers orelse &.{}, filter);
}

/// The rows of the entries in `idx_range`, each `dap[ID]`.
fn idsRange(c: *eval.Ctx, a: Allocator, user_data: ?*anyopaque, e: core.Eval, filter: []const u8, idx_range: core.Range, out: []core.Eval) Error!void {
    _ = .{ e, filter };
    const accel: *const Accel = @ptrCast(@alignCast(user_data orelse return));
    for (out, 0..) |*o, i| {
        const idx = idx_range.min + i;
        if (idx >= accel.ids.len) continue;
        o.* = try eval.bundles.evalFromString(c, try a.print("dap[{d}]", .{accel.ids[@intCast(idx)]}));
    }
}

/// The project's watches, as `collections.zig` lists them, and a new row.
fn watchesInfo(c: *eval.Ctx, a: Allocator, e: core.Eval, filter: []const u8) Error!core.TypeExpandInfo {
    _ = e;
    const watches = if (Evaluator.fromCtx(c)) |ev| ev.input.watches else &.{};
    const accel = try collections.filtered(a, filter, watches);
    return .{ .user_data = accel, .expr_count = accel.names.len + 1 };
}

/// Each watch's entry, where the session has made one.
fn watchesRange(c: *eval.Ctx, a: Allocator, user_data: ?*anyopaque, e: core.Eval, filter: []const u8, idx_range: core.Range, out: []core.Eval) Error!void {
    _ = .{ e, filter };
    const accel: *const collections.Accel = @ptrCast(@alignCast(user_data orelse return));
    const v = valuesOf(c) orelse return;
    for (out, 0..) |*o, i| {
        const idx = idx_range.min + i;
        if (idx >= accel.names.len) continue;
        const name = accel.names[@intCast(idx)];
        // until the adapter is asked, what the scope makes of it
        const id = v.watch(name) orelse v.hover(name) orelse {
            o.* = try eval.bundles.evalFromString(c, name);
            continue;
        };
        o.* = try eval.bundles.evalFromString(c, try a.print("dap[{d}]", .{id}));
    }
}

/// `rd_eval_space_read` for an entry: its text.
pub fn read(v: ?*const Values, space: core.Space, out: []u8, range: core.Range) bool {
    const values = v orelse return false;
    const e = values.get(@intCast(space.u64s[0])) orelse return false;
    if (e.value.len == 0) return range.len() == 0;
    return entity_sets.copyRange(e.value, out, range);
}
