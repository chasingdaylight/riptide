//! The collections of the engine's entities (`query:threads`,
//! `query:processes`, `query:modules`): sets whose `[i]` is the `i`th
//! entity of the kind, typed by its schema, whose members (`.label`, `.id`,
//! `.active`, a process's `.threads` and `.modules`, a module's `.exe`,
//! `.dbg` and `.vaddr_range`) are read from the entity. Ported from the RAD
//! Debugger's `src/raddbg/raddbg_eval.c` ("Control Entity List Type Hooks"
//! and "Schema Type Hooks", for entities), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. The
//! entities are those of the frame's snapshot (`snapshot.zig`).

const std = @import("std");
const rstd = @import("rstd");
const eval = @import("../../debug/eval/__root__.zig");
const call_stack_sets = @import("call_stack_sets.zig");
const Evaluator = @import("Evaluator.zig");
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
const Entity = snapshot.Entity;

/// The collections, by their names and the kind they list.
const sets = [_]struct { name: []const u8, schema: Schema }{
    .{ .name = "threads", .schema = .thread },
    .{ .name = "processes", .schema = .process },
    .{ .name = "modules", .schema = .module },
};

/// The collections as macros of `macro_map`.
pub fn insert(c: *eval.Ctx, a: Allocator, macro_map: *eval.maps.ExprMap) Error!void {
    for (sets) |s| {
        const e = try eval.expr.push(a, .leaf_offset, .{});
        e.type_key = try setType(c, s.name);
        e.space = .make(Evaluator.space_kind.meta_query);
        try macro_map.insert(a, s.name, e);
    }
}

/// The set type of the collection `name`.
pub fn setType(c: *eval.Ctx, name: []const u8) Error!core.TypeKey {
    return keys.cons(c, .{ .kind = .set, .name = name, .access = &setAccess, .expand = .{ .info = &setInfo, .range = &setRange } });
}

fn schemaOfSet(name: []const u8) ?Schema {
    for (sets) |s| if (std.mem.eql(u8, s.name, name)) return s.schema;
    return null;
}

fn entities(c: *const eval.Ctx) []const Entity {
    const ev = Evaluator.fromCtx(c) orelse return &.{};
    return ev.entities;
}

/// The `i`th entity of kind `s`.
fn nth(list: []const Entity, s: Schema, i: u64) ?*const Entity {
    var n: u64 = 0;
    for (list) |*e| {
        if (e.schema != s) continue;
        if (n == i) return e;
        n += 1;
    }
    return null;
}

/// `E_TYPE_ACCESS_FUNCTION_DEF(ctrl_entities)`: `[i]` is the `i`th entity
/// of the kind.
fn setAccess(c: *eval.Ctx, a: Allocator, overridden: ?*const IrTreeAndType, expr: *core.Expr, lhs: *const IrTreeAndType) Error!IrTreeAndType {
    _ = overridden;
    var result: IrTreeAndType = .{};
    if (expr.kind != .array_index) return result;
    const t = try eval.types.cache.typeFromKey(c, lhs.type_key);
    const s = schemaOfSet(t.name) orelse return result;
    const i = (try eval.bundles.valueEvalFromEval(c, try eval.bundles.evalFromExpr(c, expr.first.next))).value.int;
    const e = nth(entities(c), s, i) orelse return result;
    result.root = try build.setSpace(a, snapshot.entitySpace(Evaluator.space_kind.meta_ctrl_entity, e.handle, 0), try build.constU(a, 0));
    result.type_key = try entityType(c, s);
    result.mode = .value;
    return result;
}

/// The entities a collection's expansion lists, by their index of the kind.
const Accel = struct { indices: []const u64 };

/// `E_TYPE_EXPAND_INFO_FUNCTION_DEF(ctrl_entities)`: those of the kind, or
/// a process's own where the set is its member, that `filter` matches.
fn setInfo(c: *eval.Ctx, a: Allocator, e: core.Eval, filter: []const u8) Error!core.TypeExpandInfo {
    const t = try eval.types.cache.typeFromKey(c, e.irtree.type_key);
    const s = schemaOfSet(t.name) orelse return .{};
    const scope = if (e.space.kind == Evaluator.space_kind.meta_ctrl_entity) snapshot.handleOfSpace(e.space) else null;
    var scratch: std.heap.ArenaAllocator = .init(c.gpa);
    defer scratch.deinit();
    var kept: std.ArrayList(u64) = .empty;
    var n: u64 = 0;
    const list = entities(c);
    for (list) |*x| {
        if (x.schema != s) continue;
        defer n += 1;
        if (scope) |p| if (!x.process.eql(p)) continue;
        if (filter.len != 0) {
            const title = try titles.entityPlain(scratch.allocator(), Evaluator.fromCtx(c), x);
            if (!(try fuzzy.find(scratch.allocator(), filter, title)).all()) continue;
        }
        try kept.append(a, n);
    }
    const accel = try a.create(Accel);
    accel.* = .{ .indices = kept.items };
    return .{ .user_data = accel, .expr_count = kept.items.len };
}

/// `E_TYPE_EXPAND_RANGE_FUNCTION_DEF(ctrl_entities)`.
fn setRange(c: *eval.Ctx, a: Allocator, user_data: ?*anyopaque, e: core.Eval, filter: []const u8, idx_range: core.Range, out: []core.Eval) Error!void {
    _ = filter;
    const accel: *const Accel = @ptrCast(@alignCast(user_data orelse return));
    for (out, 0..) |*o, i| {
        const idx = idx_range.min + i;
        if (idx >= accel.indices.len) continue;
        o.* = try eval.bundles.evalWrap(c, e, try a.print("$[{d}]", .{accel.indices[@intCast(idx)]}));
    }
}

/// The type of an entity of kind `s`, named as its schema.
pub fn entityType(c: *eval.Ctx, s: Schema) Error!core.TypeKey {
    return keys.cons(c, .{ .kind = .set, .name = @tagName(s), .irext = &entityIrext, .access = &entityAccess, .expand = .{ .info = &schemaInfo, .range = &schemaRange } });
}

/// `E_TYPE_IREXT_FUNCTION_DEF(schema)`, for an entity: the entity.
fn entityIrext(c: *eval.Ctx, a: Allocator, expr: *core.Expr, irtree: *const IrTreeAndType) Error!core.IrExt {
    _ = .{ a, expr };
    const space = try snapshot.spaceOfTree(c, irtree.root);
    const e = snapshot.entityOf(entities(c), snapshot.handleOfSpace(space)) orelse return .{};
    return .{ .user_data = @constCast(e) };
}

/// `E_TYPE_ACCESS_FUNCTION_DEF(schema)`, for an entity's members: each in
/// the entity's space with its member's number, read from the entity.
fn entityAccess(c: *eval.Ctx, a: Allocator, overridden: ?*const IrTreeAndType, expr: *core.Expr, lhs: *const IrTreeAndType) Error!IrTreeAndType {
    _ = overridden;
    var result: IrTreeAndType = .{};
    if (expr.kind != .member_access) return result;
    const e: *const Entity = @ptrCast(@alignCast(lhs.user_data orelse return result));
    const name = expr.first.next.string;
    const n = schemas.num(e.schema, name);
    const m = schemas.member(e.schema, n) orelse return result;
    result.type_key = switch (m.kind) {
        .code_string, .expr_string, .path, .path_pt, .string => try keys.consArray(c, keys.basic(.uchar8), entityText(e, name).len, textFlags(m.kind)),
        .u64 => keys.basic(.u64),
        .bool => keys.basic(.bool),
        .vaddr_range => try vaddrRangeType(c),
        .set => if (e.schema == .thread) try call_stack_sets.setType(c) else try setType(c, name),
    };
    result.root = try build.setSpace(a, snapshot.entitySpace(Evaluator.space_kind.meta_ctrl_entity, e.handle, n), try build.constU(a, 0));
    result.mode = .offset;
    return result;
}

/// The text flags of a member of kind `k`.
pub fn textFlags(k: schemas.Kind) core.TypeFlags {
    return switch (k) {
        .code_string, .expr_string => core.TypeFlag.is_code_text,
        .path, .path_pt => core.TypeFlag.is_path_text,
        else => core.TypeFlag.is_plain_text,
    };
}

/// The `vaddr_range` struct: `min` and `max`.
pub fn vaddrRangeType(c: *eval.Ctx) Error!core.TypeKey {
    const members = [_]core.Member{
        .{ .kind = .data_field, .type_key = keys.basic(.u64), .name = "min", .off = 0 },
        .{ .kind = .data_field, .type_key = keys.basic(.u64), .name = "max", .off = 8 },
    };
    return keys.cons(c, .{ .kind = .@"struct", .name = "vaddr_range", .count = members.len, .members = &members });
}

/// An entity's text member.
fn entityText(e: *const Entity, name: []const u8) []const u8 {
    if (std.mem.eql(u8, name, "dbg")) return e.dbg_path;
    return e.name;
}

/// The members of a row's expansion.
const Members = struct { names: []const []const u8 };

fn expandedMembers(a: Allocator, s: Schema, filter: []const u8) Error!*Members {
    var scratch: std.heap.ArenaAllocator = .init(a);
    defer scratch.deinit();
    var names: std.ArrayList([]const u8) = .empty;
    for (schemas.members(s)) |m| {
        if (m.no_expand) continue;
        if (filter.len != 0 and !(try fuzzy.find(scratch.allocator(), filter, m.name)).all()) continue;
        try names.append(a, m.name);
    }
    const out = try a.create(Members);
    out.* = .{ .names = names.items };
    return out;
}

/// `E_TYPE_EXPAND_INFO_FUNCTION_DEF(schema)`: the members not left out, for
/// entities and settings entries (`cfg_sets.zig`) alike.
pub fn schemaInfo(c: *eval.Ctx, a: Allocator, e: core.Eval, filter: []const u8) Error!core.TypeExpandInfo {
    const t = try eval.types.cache.typeFromKey(c, e.irtree.type_key);
    const s = schemas.fromName(t.name) orelse return .{};
    const m = try expandedMembers(a, s, filter);
    return .{ .user_data = m, .expr_count = m.names.len };
}

/// `E_TYPE_EXPAND_RANGE_FUNCTION_DEF(schema)`: each as `$.NAME`.
pub fn schemaRange(c: *eval.Ctx, a: Allocator, user_data: ?*anyopaque, e: core.Eval, filter: []const u8, idx_range: core.Range, out: []core.Eval) Error!void {
    _ = filter;
    const m: *const Members = @ptrCast(@alignCast(user_data orelse return));
    for (out, 0..) |*o, i| {
        const idx = idx_range.min + i;
        if (idx >= m.names.len) continue;
        o.* = try eval.bundles.evalWrap(c, e, try a.print("$.{s}", .{m.names[@intCast(idx)]}));
    }
}

/// `rd_eval_space_read` for an entity's member: its bytes.
pub fn read(list: []const Entity, space: core.Space, out: []u8, range: core.Range) bool {
    const e = snapshot.entityOf(list, snapshot.handleOfSpace(space)) orelse return false;
    const m = schemas.member(e.schema, space.u64s[2]) orelse return false;
    var word: [16]u8 = @splat(0);
    const data: []const u8 = switch (m.kind) {
        .code_string, .expr_string, .path, .path_pt, .string => entityText(e, m.name),
        .u64 => blk: {
            std.mem.writeInt(u64, word[0..8], e.os_id, .little);
            break :blk word[0..8];
        },
        .bool => blk: {
            word[0] = @intFromBool(!titles.isFrozen(list, e));
            break :blk word[0..1];
        },
        .vaddr_range => blk: {
            std.mem.writeInt(u64, word[0..8], e.vaddr_range[0], .little);
            std.mem.writeInt(u64, word[8..16], e.vaddr_range[1], .little);
            break :blk &word;
        },
        .set => return false,
    };
    return copyRange(data, out, range);
}

/// Copies what `data` has of `range` into `out`, the rest zero, as the
/// reference reads a part where a read goes past the end; false where it
/// has none of it.
pub fn copyRange(data: []const u8, out: []u8, range: core.Range) bool {
    const got = range.intersect(.{ .max = data.len });
    if (got.min >= got.max) return false;
    const n: usize = @intCast(got.len());
    @memset(out[0..@intCast(range.len())], 0);
    @memcpy(out[0..n], data[@intCast(got.min)..][0..n]);
    return true;
}
