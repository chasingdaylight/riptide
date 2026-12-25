//! The context's caches of types, of their data members and of their
//! enum values, with lookups by name and by fuzzy filter. Ported from the
//! RAD Debugger's `eval/eval_types.c` ("Cache Lookups") at d33d0a49 (MIT;
//! Epic Games Tools).

const std = @import("std");
const rstd = @import("rstd");
const core = @import("../core.zig");
const info = @import("info.zig");
const members_ = @import("members.zig");
const Ctx = @import("../Ctx.zig");

const TypeKey = core.TypeKey;
const Type = core.Type;
const Member = core.Member;
const EnumVal = core.EnumVal;
const Error = core.Error;
const fuzzy = rstd.rgl.drawlist.fuzzy;

/// `e_type_from_key`: the type `key` names, unpacked once per context.
pub fn typeFromKey(c: *Ctx, key: TypeKey) Error!*const Type {
    if (c.type_cache.get(key)) |t| return t;
    const t = try info.pushTypeFromKey(c, c.arena(), key);
    try c.type_cache.put(c.arena(), key, t);
    return t;
}

/// `e_member_cache_node_from_type_key`.
fn memberNode(c: *Ctx, key: TypeKey) Error!*Ctx.MemberCacheNode {
    if (c.member_cache.get(key)) |n| return n;
    const a = c.arena();
    const node = try a.create(Ctx.MemberCacheNode);
    node.* = .{ .members = try members_.dataMembersFromKey(c, a, key) };
    for (node.members, 0..) |m, i| {
        const slot = try node.by_name.getOrPut(a, m.name);
        if (!slot.found_existing) slot.value_ptr.* = i;
    }
    try c.member_cache.put(a, key, node);
    return node;
}

/// `e_type_data_members_from_key_filter__cached`: the data members whose
/// names match `filter` fuzzily; all of them where it is empty.
pub fn dataMembersFiltered(c: *Ctx, key: TypeKey, filter: []const u8) Error![]const Member {
    const node = try memberNode(c, key);
    if (filter.len == 0) return node.members;
    if (node.filtered.get(filter)) |m| return m;
    const a = c.arena();
    var scratch: std.heap.ArenaAllocator = .init(c.gpa);
    defer scratch.deinit();
    var out: std.ArrayList(Member) = .empty;
    for (node.members) |m| {
        _ = scratch.reset(.retain_capacity);
        if ((try fuzzy.find(scratch.allocator(), filter, m.name)).all()) try out.append(a, m);
    }
    try node.filtered.put(a, try a.dupe(u8, filter), out.items);
    return out.items;
}

/// `e_type_data_members_from_key__cached`.
pub fn dataMembers(c: *Ctx, key: TypeKey) Error![]const Member {
    return (try memberNode(c, key)).members;
}

/// `e_type_member_from_key_name__cached`: the first data member named
/// `name`; a zero member where there is none.
pub fn memberFromName(c: *Ctx, key: TypeKey, name: []const u8) Error!Member {
    const node = try memberNode(c, key);
    const i = node.by_name.get(name) orelse return .{};
    return node.members[@intCast(i)];
}

/// `e_enum_val_cache_node_from_type_key`.
fn enumValNode(c: *Ctx, key: TypeKey) Error!*Ctx.EnumValCacheNode {
    if (c.enum_val_cache.get(key)) |n| return n;
    const a = c.arena();
    const node = try a.create(Ctx.EnumValCacheNode);
    node.* = .{};
    const t = try typeFromKey(c, key);
    if (t.kind == .@"enum") {
        node.is_enum = true;
        for (t.enum_vals orelse &.{}, 0..) |v, i| {
            const slot = try node.by_name.getOrPut(a, v.name);
            if (!slot.found_existing) slot.value_ptr.* = i;
        }
    }
    try c.enum_val_cache.put(a, key, node);
    return node;
}

fn enumValsOf(t: *const Type) []const EnumVal {
    if (t.kind != .@"enum") return &.{};
    return t.enum_vals orelse &.{};
}

/// `e_type_enum_vals_from_key_filter__cached`.
pub fn enumValsFiltered(c: *Ctx, key: TypeKey, filter: []const u8) Error![]const EnumVal {
    const node = try enumValNode(c, key);
    const t = try typeFromKey(c, key);
    if (filter.len == 0) return enumValsOf(t);
    if (node.filtered.get(filter)) |v| return v;
    const a = c.arena();
    var scratch: std.heap.ArenaAllocator = .init(c.gpa);
    defer scratch.deinit();
    var out: std.ArrayList(EnumVal) = .empty;
    for (enumValsOf(t)) |v| {
        _ = scratch.reset(.retain_capacity);
        if ((try fuzzy.find(scratch.allocator(), filter, v.name)).all()) try out.append(a, v);
    }
    try node.filtered.put(a, try a.dupe(u8, filter), out.items);
    return out.items;
}

/// `e_type_enum_vals_from_key__cached`.
pub fn enumVals(c: *Ctx, key: TypeKey) Error![]const EnumVal {
    return enumValsFiltered(c, key, "");
}

/// `e_type_enum_val_from_key_name__cached`: the value named `name`, or
/// `name` behind the enum's name, directly or with `_` (`Color_Red` for
/// `Red`); a zero value where there is none. The reference looks the
/// three up in the one hash slot of `name`; this looks up each.
pub fn enumValFromName(c: *Ctx, key: TypeKey, name: []const u8) Error!EnumVal {
    const node = try enumValNode(c, key);
    if (!node.is_enum) return .{};
    const t = try typeFromKey(c, key);
    const vals = enumValsOf(t);
    var scratch: std.heap.ArenaAllocator = .init(c.gpa);
    defer scratch.deinit();
    const sa = scratch.allocator();
    const names = [_][]const u8{ name, try sa.print("{s}{s}", .{ t.name, name }), try sa.print("{s}_{s}", .{ t.name, name }) };
    for (names) |n| {
        if (node.by_name.get(n)) |i| return vals[@intCast(i)];
    }
    return .{};
}
