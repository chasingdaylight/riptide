//! The collections of the debug info's tables (`query:globals`,
//! `query:thread_locals`, `query:procedures`, `query:types`): sets whose
//! expansion is the elements of that table in every module of the scope
//! whose names hold the filter's parts, fewest bytes missed first. Ported
//! from the RAD Debugger's `src/raddbg/raddbg_eval.c` (the
//! `debug_info_table` type hooks) and the macros of `rd_frame`
//! (`src/raddbg/raddbg_core.c`, "add macros for debug info table
//! collections"), commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright
//! (c) Epic Games Tools. The reference searches every debug info loaded,
//! on its own threads; here, the modules of the stopped process, as the
//! tables are built.
// cspell:ignore udts irtree

const std = @import("std");
const eval = @import("../../debug/eval/__root__.zig");
const info = @import("../../debug/info/__root__.zig");
const rdi = @import("rstd").rdi;
const Evaluator = @import("Evaluator.zig");

const Allocator = std.mem.Allocator;
const core = eval.core;
const Error = core.Error;
const SearchItem = info.SearchItem;
const Target = info.search.Target;
const hash = eval.viz.core.hashFromSeedString;

/// The collections by name, and the table each lists.
pub const tables = [_]struct { name: []const u8, target: Target }{
    .{ .name = "procedures", .target = .procedures },
    .{ .name = "thread_locals", .target = .thread_variables },
    .{ .name = "globals", .target = .global_variables },
    .{ .name = "types", .target = .udts },
};

/// The table's items, as an expansion's accelerator.
const Accel = struct { target: Target, items: []const SearchItem };

/// The collections as macros of `macro_map`, in the meta query space.
pub fn insert(c: *eval.Ctx, a: Allocator, macro_map: *eval.maps.ExprMap) Error!void {
    for (tables) |t| {
        const e = try eval.expr.push(a, .leaf_offset, .{});
        e.type_key = try eval.types.keys.cons(c, .{
            .kind = .set,
            .flags = core.TypeFlag.stub_single_line_expansion,
            .name = t.name,
            .expand = .{ .info = &tableInfo, .range = &tableRange, .id_from_num = &idFromNum, .num_from_id = &numFromId },
        });
        e.space = .make(Evaluator.space_kind.meta_query);
        try macro_map.insert(a, t.name, e);
    }
}

fn targetOf(name: []const u8) ?Target {
    for (tables) |t| if (std.mem.eql(u8, t.name, name)) return t.target;
    return null;
}

/// The items of `target` in the scope's debug infos matching `filter`: each
/// item's key is its debug info's number.
pub fn search(c: *eval.Ctx, a: Allocator, target: Target, filter: []const u8) Error![]SearchItem {
    var items: std.ArrayList(SearchItem) = .empty;
    for (c.base.dbg_infos, 1..) |d, num| {
        const key: info.Key = .{ .u64 = .{ num, 0 } };
        try info.search.searchParsed(c.gpa, a, d.rdi, key, target, filter, &items);
    }
    return info.search.sorted(a, items.items);
}

/// `E_TYPE_EXPAND_INFO_FUNCTION_DEF(debug_info_table)`.
fn tableInfo(c: *eval.Ctx, a: Allocator, e: core.Eval, filter: []const u8) Error!core.TypeExpandInfo {
    const t = try eval.types.cache.typeFromKey(c, e.irtree.type_key);
    const target = targetOf(t.name) orelse return .{};
    const accel = try a.create(Accel);
    accel.* = .{ .target = target, .items = try search(c, a, target, filter) };
    return .{ .user_data = accel, .expr_count = accel.items.len };
}

/// The name of `item`, fully qualified, in `a`.
fn nameOf(a: Allocator, p: *const rdi.Parsed, target: Target, idx: u64) Allocator.Error![]const u8 {
    return switch (target) {
        .procedures => rdi.local.fullyQualifiedSymbol(a, p, p.element(.procedures, idx)),
        .global_variables => rdi.local.fullyQualifiedSymbol(a, p, p.element(.global_variables, idx)),
        .thread_variables => rdi.local.fullyQualifiedSymbol(a, p, p.element(.thread_variables, idx)),
        .constants => rdi.local.fullyQualifiedSymbol(a, p, p.element(.constants, idx)),
        .udts => rdi.local.fullyQualifiedUdt(a, p, p.element(.udts, idx)),
        .source_files => rdi.local.pathFromPathNodeIdx(a, p, p.element(.source_files, idx).file_path_node_idx),
    };
}

/// An expression that evaluates the element named `name`: the name, or
/// the name in backticks where it is more than identifiers and dots.
pub fn exprOf(a: Allocator, name: []const u8) Allocator.Error![]const u8 {
    const tokens = try eval.token.fromText(a, name);
    for (tokens) |t| {
        const s = name[@intCast(t.range.min)..@intCast(t.range.max)];
        if (t.kind != .identifier and !std.mem.eql(u8, s, ".")) return a.print("`{s}`", .{name});
    }
    return name;
}

/// `E_TYPE_EXPAND_RANGE_FUNCTION_DEF(debug_info_table)`.
fn tableRange(c: *eval.Ctx, a: Allocator, user_data: ?*anyopaque, e: core.Eval, filter: []const u8, idx_range: core.Range, out: []core.Eval) Error!void {
    _ = .{ e, filter };
    const accel: *const Accel = @ptrCast(@alignCast(user_data orelse return));
    for (out, 0..) |*o, i| {
        const idx = idx_range.min + i;
        if (idx >= accel.items.len) continue;
        const item = accel.items[@intCast(idx)];
        const num = item.key.u64[0];
        if (num == 0 or num > c.base.dbg_infos.len) continue;
        const name = try nameOf(a, c.base.dbg_infos[@intCast(num - 1)].rdi, accel.target, item.idx);
        o.* = try eval.bundles.evalFromString(c, try exprOf(a, name));
    }
}

/// The reference's hash of an item's key and index.
fn idOf(item: SearchItem) u64 {
    var h: u64 = 5381;
    h = hash(h, std.mem.asBytes(&item.key.u64[0]));
    h = hash(h, std.mem.asBytes(&item.key.u64[1]));
    return hash(h, std.mem.asBytes(&item.idx));
}

/// `E_TYPE_EXPAND_ID_FROM_NUM_FUNCTION_DEF(debug_info_table)`.
fn idFromNum(user_data: ?*anyopaque, num: u64) u64 {
    const accel: *const Accel = @ptrCast(@alignCast(user_data orelse return 0));
    if (num == 0 or num > accel.items.len) return 0;
    return idOf(accel.items[@intCast(num - 1)]);
}

/// `E_TYPE_EXPAND_NUM_FROM_ID_FUNCTION_DEF(debug_info_table)`.
fn numFromId(user_data: ?*anyopaque, id: u64) u64 {
    const accel: *const Accel = @ptrCast(@alignCast(user_data orelse return 0));
    for (accel.items, 1..) |it, num| if (idOf(it) == id) return num;
    return 0;
}
