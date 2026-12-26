//! The collections the debugger's views are tables of, as macros of the
//! evaluation scope (`query:locals`, `query:registers`, `query:watches`):
//! sets whose expansion is the locals in scope, the registers of the
//! thread's architecture, and the project's watch expressions with a row
//! for a new one. Ported from the RAD Debugger's `src/raddbg/raddbg_eval.c`
//! (the `locals`, `registers` and `watches` type hooks) and the collection
//! macros of `rd_frame` (`src/raddbg/raddbg_core.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. The
//! reference keeps its watches in its config tree; here they are the
//! project's, which the evaluator holds.

const std = @import("std");
const rstd = @import("rstd");
const eval = @import("../../debug/eval/__root__.zig");
const Evaluator = @import("Evaluator.zig");

const Allocator = std.mem.Allocator;
const core = eval.core;
const fuzzy = rstd.rgl.drawlist.fuzzy;
const Error = core.Error;

/// The id of the row that adds a watch: `max_U64`, as the reference's.
pub const new_row_id = std.math.maxInt(u64);

/// The names a collection's rows evaluate, chosen at its expansion.
pub const Accel = struct { names: []const []const u8 };

/// The collections as macros of `macro_map`: a set type each, in the
/// meta query space.
pub fn insert(c: *eval.Ctx, a: Allocator, macro_map: *eval.maps.ExprMap) Error!void {
    const Info = struct { name: []const u8, flags: core.TypeFlags = 0, expand: core.TypeExpandRule };
    const table = [_]Info{
        .{ .name = "locals", .expand = .{ .info = &localsInfo, .range = &namesRange } },
        .{ .name = "registers", .expand = .{ .info = &registersInfo, .range = &registersRange } },
        .{
            .name = "watches",
            .flags = core.TypeFlag.editable_children | core.TypeFlag.stub_single_line_expansion,
            .expand = .{ .info = &watchesInfo, .range = &namesRange, .id_from_num = &watchesIdFromNum, .num_from_id = &watchesNumFromId },
        },
    };
    for (table) |t| {
        const e = try eval.expr.push(a, .leaf_offset, .{});
        e.type_key = try eval.types.keys.cons(c, .{ .kind = .set, .flags = t.flags, .name = t.name, .expand = t.expand });
        e.space = .make(Evaluator.space_kind.meta_query);
        try macro_map.insert(a, t.name, e);
    }
}

/// `names` that `filter` fuzzily matches, as an expansion's accelerator.
pub fn filtered(a: Allocator, filter: []const u8, names: []const []const u8) Error!*Accel {
    var scratch: std.heap.ArenaAllocator = .init(a);
    defer scratch.deinit();
    var kept: std.ArrayList([]const u8) = .empty;
    for (names) |n| if ((try fuzzy.find(scratch.allocator(), filter, n)).all()) try kept.append(a, n);
    const accel = try a.create(Accel);
    accel.* = .{ .names = kept.items };
    return accel;
}

/// `E_TYPE_EXPAND_INFO_FUNCTION_DEF(locals)`: in the order of their numbers.
fn localsInfo(c: *eval.Ctx, a: Allocator, e: core.Eval, filter: []const u8) Error!core.TypeExpandInfo {
    _ = e;
    const nodes = try a.dupe(eval.maps.NumMap.Node, c.ir.locals_map.nodes());
    eval.maps.NumMap.sortByNum(nodes);
    const first = if (Evaluator.fromCtx(c)) |ev| ev.stop_names else &.{};
    const names = try a.alloc([]const u8, first.len + nodes.len);
    @memcpy(names[0..first.len], first);
    for (nodes, names[first.len..]) |n, *s| s.* = n.string;
    const accel = try filtered(a, filter, names);
    return .{ .user_data = accel, .expr_count = accel.names.len };
}

/// `E_TYPE_EXPAND_INFO_FUNCTION_DEF(registers)`: the registers that are no
/// part of another, but for those the architecture has not, as the thread's
/// block has them.
fn registersInfo(c: *eval.Ctx, a: Allocator, e: core.Eval, filter: []const u8) Error!core.TypeExpandInfo {
    _ = e;
    var names: std.ArrayList([]const u8) = .empty;
    if (c.base.thread_arch != .null) {
        var codes: std.ArrayList(usize) = .empty;
        const info = rstd.arch.infoFromArch(c.base.thread_arch);
        for (info.names, 0..) |n, code| {
            if (code == 0 or n.len == 0 or (code < info.bases.len and info.bases[code] != 0)) continue;
            try codes.append(a, code);
        }
        std.mem.sort(usize, codes.items, info, struct {
            fn before(i: *const rstd.arch.Info, x: usize, y: usize) bool {
                return i.ranges[x].min < i.ranges[y].min;
            }
        }.before);
        for (codes.items) |code| try names.append(a, info.names[code]);
    }
    const accel = try filtered(a, filter, names.items);
    return .{ .user_data = accel, .expr_count = accel.names.len };
}

/// `E_TYPE_EXPAND_INFO_FUNCTION_DEF(watches)`: one more row, for a new
/// watch.
fn watchesInfo(c: *eval.Ctx, a: Allocator, e: core.Eval, filter: []const u8) Error!core.TypeExpandInfo {
    _ = e;
    const watches = if (Evaluator.fromCtx(c)) |ev| ev.input.watches else &.{};
    const accel = try filtered(a, filter, watches);
    return .{ .user_data = accel, .expr_count = accel.names.len + 1 };
}

/// The rows of the names in `idx_range`; past them, nil rows.
fn namesRange(c: *eval.Ctx, a: Allocator, user_data: ?*anyopaque, e: core.Eval, filter: []const u8, idx_range: core.Range, out: []core.Eval) Error!void {
    _ = .{ a, e, filter };
    const accel: *const Accel = @ptrCast(@alignCast(user_data orelse return));
    for (out, 0..) |*o, i| {
        const idx = idx_range.min + i;
        if (idx >= accel.names.len) continue;
        o.* = try eval.bundles.evalFromString(c, accel.names[@intCast(idx)]);
    }
}

/// `E_TYPE_EXPAND_RANGE_FUNCTION_DEF(registers)`: each as `reg:NAME`.
fn registersRange(c: *eval.Ctx, a: Allocator, user_data: ?*anyopaque, e: core.Eval, filter: []const u8, idx_range: core.Range, out: []core.Eval) Error!void {
    _ = .{ e, filter };
    const accel: *const Accel = @ptrCast(@alignCast(user_data orelse return));
    for (out, 0..) |*o, i| {
        const idx = idx_range.min + i;
        if (idx >= accel.names.len) continue;
        o.* = try eval.bundles.evalFromString(c, try a.print("reg:{s}", .{accel.names[@intCast(idx)]}));
    }
}

/// A watch's id is its number; the new row's is `new_row_id`.
pub fn watchesIdFromNum(user_data: ?*anyopaque, num: u64) u64 {
    const accel: *const Accel = @ptrCast(@alignCast(user_data orelse return 0));
    if (1 <= num and num <= accel.names.len) return num;
    if (num == accel.names.len + 1) return new_row_id;
    return 0;
}

pub fn watchesNumFromId(user_data: ?*anyopaque, id: u64) u64 {
    const accel: *const Accel = @ptrCast(@alignCast(user_data orelse return 0));
    if (id == new_row_id) return accel.names.len + 1;
    if (1 <= id and id <= accel.names.len) return id;
    return 0;
}
