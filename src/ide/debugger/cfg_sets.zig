//! The collections of the settings for the debugger (`query:breakpoints`,
//! `query:targets`, `query:file_path_maps`): sets whose `[i]` is the `i`th
//! breakpoint, target or map, typed by its schema, whose members are read
//! from the entry. Ported from the RAD Debugger's
//! `src/raddbg/raddbg_eval.c` ("Config Collection Type Hooks", `cfgs_slice`,
//! and "Schema Type Hooks", for settings) and the settings reads of
//! `rd_eval_space_read` (`src/raddbg/raddbg_core.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. The
//! reference reads its configuration tree; here the entries are the
//! project's, which the evaluator copies, and an entry's ID is its number
//! from 1. The collections' command rows are not here.

const std = @import("std");
const rstd = @import("rstd");
const eval = @import("../../debug/eval/__root__.zig");
const Evaluator = @import("Evaluator.zig");
const cmd_sets = @import("cmd_sets.zig");
const entity_sets = @import("entity_sets.zig");
const schemas = @import("schemas.zig");
const snapshot = @import("snapshot.zig");
const titles = @import("titles.zig");

const Allocator = std.mem.Allocator;
const core = eval.core;
const build = eval.ir.build;
const keys = eval.types.keys;
const fuzzy = rstd.rgl.drawlist.fuzzy;
const Error = core.Error;
const IrTreeAndType = core.IrTreeAndType;
const Schema = schemas.Schema;
const Cfg = snapshot.Cfg;

const sets = [_]struct { name: []const u8, schema: Schema }{
    .{ .name = "breakpoints", .schema = .breakpoint },
    .{ .name = "targets", .schema = .target },
    .{ .name = "file_path_maps", .schema = .file_path_map },
};

pub fn insert(c: *eval.Ctx, a: Allocator, macro_map: *eval.maps.ExprMap) Error!void {
    for (sets) |s| {
        const e = try eval.expr.push(a, .leaf_offset, .{});
        e.type_key = try keys.cons(c, .{
            .kind = .set,
            .name = s.name,
            .access = &setAccess,
            .expand = .{ .info = &setInfo, .range = &setRange, .id_from_num = &idFromNum, .num_from_id = &numFromId },
        });
        e.space = .make(Evaluator.space_kind.meta_query);
        try macro_map.insert(a, s.name, e);
    }
}

fn schemaOfSet(name: []const u8) ?Schema {
    for (sets) |s| if (std.mem.eql(u8, s.name, name)) return s.schema;
    return null;
}

fn cfgs(c: *const eval.Ctx) []const Cfg {
    const ev = Evaluator.fromCtx(c) orelse return &.{};
    return ev.cfgs;
}

/// `E_TYPE_ACCESS_FUNCTION_DEF(cfgs_slice)`: `[i]` is entry `i`.
fn setAccess(c: *eval.Ctx, a: Allocator, overridden: ?*const IrTreeAndType, expr: *core.Expr, lhs: *const IrTreeAndType) Error!IrTreeAndType {
    _ = overridden;
    var result: IrTreeAndType = .{};
    if (expr.kind != .array_index) return result;
    const t = try eval.types.cache.typeFromKey(c, lhs.type_key);
    const s = schemaOfSet(t.name) orelse return result;
    const i = (try eval.bundles.valueEvalFromEval(c, try eval.bundles.evalFromExpr(c, expr.first.next))).value.int;
    const cfg = snapshot.cfgOf(cfgs(c), s, @intCast(i)) orelse return result;
    result.root = try build.setSpace(a, snapshot.cfgSpace(Evaluator.space_kind.meta_cfg, s, cfg.index, 0), try build.constU(a, 0));
    result.type_key = try cfgType(c, s);
    result.mode = .value;
    return result;
}

/// The commands an expansion lists, then the entries, by index.
const Accel = struct { cmds: []const cmd_sets.Kind, indices: []const usize };

/// The bit of a command row's ID.
const cmd_id_bit: u64 = 1 << 63;

/// `E_TYPE_EXPAND_INFO_FUNCTION_DEF(cfgs_slice)`: the commands of the
/// collection, and the entries whose title `filter` matches.
fn setInfo(c: *eval.Ctx, a: Allocator, e: core.Eval, filter: []const u8) Error!core.TypeExpandInfo {
    const t = try eval.types.cache.typeFromKey(c, e.irtree.type_key);
    const s = schemaOfSet(t.name) orelse return .{};
    var scratch: std.heap.ArenaAllocator = .init(c.gpa);
    defer scratch.deinit();
    var kept: std.ArrayList(usize) = .empty;
    for (cfgs(c)) |*cfg| {
        if (cfg.schema != s) continue;
        if (filter.len != 0) {
            const title = try titles.cfgPlain(scratch.allocator(), cfg);
            if (!(try fuzzy.find(scratch.allocator(), filter, title)).all()) continue;
        }
        try kept.append(a, cfg.index);
    }
    const accel = try a.create(Accel);
    accel.* = .{ .cmds = cmd_sets.ofSet(s), .indices = kept.items };
    return .{ .user_data = accel, .expr_count = accel.cmds.len + kept.items.len };
}

fn setRange(c: *eval.Ctx, a: Allocator, user_data: ?*anyopaque, e: core.Eval, filter: []const u8, idx_range: core.Range, out: []core.Eval) Error!void {
    _ = filter;
    const accel: *const Accel = @ptrCast(@alignCast(user_data orelse return));
    for (out, 0..) |*o, i| {
        if (idx_range.min + i < accel.cmds.len) {
            o.* = try eval.bundles.evalFromString(c, try a.print("query:commands.{t}", .{accel.cmds[@intCast(idx_range.min + i)]}));
            continue;
        }
        const idx = idx_range.min + i - accel.cmds.len;
        if (idx >= accel.indices.len) continue;
        o.* = try eval.bundles.evalWrap(c, e, try a.print("$[{d}]", .{accel.indices[@intCast(idx)]}));
    }
}

/// An entry's ID is its index from 1, as the row keys keep it.
fn idFromNum(user_data: ?*anyopaque, num: u64) u64 {
    const accel: *const Accel = @ptrCast(@alignCast(user_data orelse return 0));
    if (num != 0 and num <= accel.cmds.len) return num | cmd_id_bit;
    if (num == 0 or num > accel.cmds.len + accel.indices.len) return 0;
    return accel.indices[@intCast(num - accel.cmds.len - 1)] + 1;
}

fn numFromId(user_data: ?*anyopaque, id: u64) u64 {
    const accel: *const Accel = @ptrCast(@alignCast(user_data orelse return 0));
    if (id & cmd_id_bit != 0) return id & ~cmd_id_bit;
    for (accel.indices, accel.cmds.len + 1..) |idx, n| if (idx + 1 == id) return n;
    return 0;
}

/// The type of an entry of `s`, named as its schema.
pub fn cfgType(c: *eval.Ctx, s: Schema) Error!core.TypeKey {
    return keys.cons(c, .{ .kind = .set, .name = @tagName(s), .irext = &cfgIrext, .access = &cfgAccess, .expand = .{ .info = &entity_sets.schemaInfo, .range = &entity_sets.schemaRange } });
}

fn cfgIrext(c: *eval.Ctx, a: Allocator, expr: *core.Expr, irtree: *const IrTreeAndType) Error!core.IrExt {
    _ = .{ a, expr };
    const ref = snapshot.cfgOfSpace(try snapshot.spaceOfTree(c, irtree.root)) orelse return .{};
    const cfg = snapshot.cfgOf(cfgs(c), ref.schema, ref.index) orelse return .{};
    return .{ .user_data = @constCast(cfg) };
}

/// `E_TYPE_ACCESS_FUNCTION_DEF(schema)`, for an entry's members.
fn cfgAccess(c: *eval.Ctx, a: Allocator, overridden: ?*const IrTreeAndType, expr: *core.Expr, lhs: *const IrTreeAndType) Error!IrTreeAndType {
    _ = overridden;
    var result: IrTreeAndType = .{};
    if (expr.kind != .member_access) return result;
    const cfg: *const Cfg = @ptrCast(@alignCast(lhs.user_data orelse return result));
    const n = schemas.num(cfg.schema, expr.first.next.string);
    const m = schemas.member(cfg.schema, n) orelse return result;
    result.type_key = switch (m.kind) {
        .code_string, .expr_string, .path, .path_pt, .string => try keys.consArray(c, keys.basic(.uchar8), cfg.values[@intCast(n - 1)].len, entity_sets.textFlags(m.kind)),
        .u64 => keys.basic(.u64),
        .bool => keys.basic(.bool),
        .vaddr_range => try entity_sets.vaddrRangeType(c),
        .set => return result,
    };
    result.root = try build.setSpace(a, snapshot.cfgSpace(Evaluator.space_kind.meta_cfg, cfg.schema, cfg.index, n), try build.constU(a, 0));
    result.mode = .offset;
    return result;
}

/// `rd_eval_space_read` for an entry's member: its bytes.
pub fn read(list: []const Cfg, space: core.Space, out: []u8, range: core.Range) bool {
    const ref = snapshot.cfgOfSpace(space) orelse return false;
    const cfg = snapshot.cfgOf(list, ref.schema, ref.index) orelse return false;
    const n = space.u64s[1];
    const m = schemas.member(cfg.schema, n) orelse return false;
    var word: [8]u8 = @splat(0);
    const data: []const u8 = switch (m.kind) {
        .code_string, .expr_string, .path, .path_pt, .string => cfg.values[@intCast(n - 1)],
        .u64 => blk: {
            std.mem.writeInt(u64, &word, cfg.hit_count, .little);
            break :blk &word;
        },
        .bool => blk: {
            const on = if (std.mem.eql(u8, m.name, "enabled")) cfg.enabled else cfg.values[@intCast(n - 1)].len != 0;
            word[0] = @intFromBool(on);
            break :blk word[0..1];
        },
        .vaddr_range, .set => return false,
    };
    return entity_sets.copyRange(data, out, range);
}
