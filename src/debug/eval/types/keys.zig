//! Type keys: basic, from debug information, registers, and constructed
//! types made as they are needed (pointers, arrays, lenses, meta tags),
//! with their kinds and sizes. Ported from the RAD Debugger's
//! `eval/eval_types.c` ("key constructors", "constructed type
//! construction", "type key -> info extraction") at d33d0a49 (MIT; Epic
//! Games Tools).
// cspell:ignore wyhash

const std = @import("std");
const rstd = @import("rstd");
const core = @import("../core.zig");
const kinds = @import("kinds.zig");
const expr_ = @import("../expr.zig");
const Ctx = @import("../Ctx.zig");

const TypeKey = core.TypeKey;
const TypeKind = core.TypeKind;
const Params = core.ConsTypeParams;
const Error = core.Error;

pub const kindFromRdi = kinds.fromRdi;

/// `e_type_key_basic`.
pub fn basic(kind: TypeKind) TypeKey {
    return .{ .kind = .basic, .u32s = .{ @backingInt(kind), 0, 0 } };
}

/// `e_type_key_ext`: a type of debug information number `rdi_num`; a
/// basic key where the kind is basic.
pub fn ext(kind: TypeKind, type_idx: u32, rdi_num: u32) TypeKey {
    if (kind.isBasic()) return basic(kind);
    return .{ .kind = .ext, .u32s = .{ @backingInt(kind), type_idx, rdi_num } };
}

/// `e_type_key_reg`: the type of register `code` of `arch`.
pub fn reg(arch: core.Arch, code: rstd.arch.RegCode) TypeKey {
    return .{ .kind = .reg, .u32s = .{ @backingInt(arch), code, 0 } };
}

/// `e_type_kind_from_key`.
pub fn kindFromKey(key: TypeKey) TypeKind {
    return switch (key.kind) {
        .basic, .ext, .cons => TypeKind.fromInt(key.u32s[0]),
        .reg => .@"union",
        .null => .null,
    };
}

/// A hash of what `e_hash_from_cons_type_params` hashes.
fn hashParams(p: *const Params) u64 {
    var h: std.hash.Wyhash = .init(5381);
    h.update(std.mem.asBytes(&@backingInt(p.kind)));
    h.update(std.mem.asBytes(&p.direct_key));
    h.update(std.mem.asBytes(&p.count));
    h.update(std.mem.asBytes(&p.depth));
    h.update(p.name);
    return h.final();
}

/// `e_cons_type_params_match`. Lenses never match: each is its own type.
fn paramsMatch(l: *const Params, r: *const Params) bool {
    if (l.kind == .lens or l.kind != r.kind or l.flags != r.flags or !std.mem.eql(u8, l.name, r.name) or
        !l.direct_key.eql(r.direct_key) or l.count != r.count or l.depth != r.depth) return false;
    if (l.members) |lm| if (r.members) |rm| {
        for (0..@intCast(l.count)) |i| {
            if (lm[i].kind != rm[i].kind or !lm[i].type_key.eql(rm[i].type_key) or !std.mem.eql(u8, lm[i].name, rm[i].name) or lm[i].off != rm[i].off) return false;
        }
    };
    if (l.enum_vals) |le| if (r.enum_vals) |re| {
        for (0..@intCast(l.count)) |i| {
            if (le[i].val != re[i].val or !std.mem.eql(u8, le[i].name, re[i].name)) return false;
        }
    };
    return true;
}

/// `e_type_key_cons_`: the constructed type of `params`, made once per
/// content and kept until the context's next `selectBase`.
pub fn cons(c: *Ctx, params: Params) Error!TypeKey {
    const a = c.arena();
    const hash = hashParams(&params);
    const slot = try c.cons_by_content.getOrPut(a, hash);
    if (!slot.found_existing) slot.value_ptr.* = .empty;
    for (slot.value_ptr.items) |n| {
        if (paramsMatch(&params, &n.params)) return n.key;
    }
    const key: TypeKey = .{ .kind = .cons, .u32s = .{ @backingInt(params.kind), c.cons_id_gen, 0 } };
    c.cons_id_gen += 1;
    const node = try a.create(Ctx.ConsTypeNode);
    node.* = .{ .key = key, .params = params, .byte_size = 0 };
    node.params.name = try a.dupe(u8, params.name);
    // The reference fills in the default range and identity hooks here;
    // a null hook of a rule that has `info` means the default (core.zig).
    try slot.value_ptr.append(a, node);
    try c.cons_by_key.put(a, key, node);
    if (params.members) |members| {
        const copy = try a.alloc(core.Member, @intCast(params.count));
        for (copy, members[0..copy.len]) |*d, s| {
            d.* = s;
            d.name = try a.dupe(u8, s.name);
            d.inheritance_key_chain = try a.dupe(TypeKey, s.inheritance_key_chain);
            node.byte_size = @max(node.byte_size, d.off + byteSizeFromKey(c, d.type_key));
        }
        node.params.members = copy;
    } else if (params.enum_vals) |vals| {
        const copy = try a.alloc(core.EnumVal, @intCast(params.count));
        for (copy, vals[0..copy.len]) |*d, s| d.* = .{ .name = try a.dupe(u8, s.name), .val = s.val };
        node.params.enum_vals = copy;
        node.byte_size = byteSizeFromKey(c, node.params.direct_key);
    } else if (params.args) |args| {
        const copy = try a.alloc(*core.Expr, @intCast(params.count));
        for (copy, args[0..copy.len]) |*d, s| d.* = try expr_.copy(a, s);
        node.params.args = copy;
    } else switch (params.kind) {
        .ptr => node.byte_size = node.params.arch.bitSize() / 8,
        .array => node.byte_size = byteSizeFromKey(c, node.params.direct_key) * node.params.count,
        else => node.byte_size = byteSizeFromKey(c, node.params.direct_key),
    }
    return key;
}

/// `e_type_key_cons_array`.
pub fn consArray(c: *Ctx, element: TypeKey, count: u64, flags: core.TypeFlags) Error!TypeKey {
    return cons(c, .{ .kind = .array, .direct_key = element, .count = count, .flags = flags });
}

/// `e_type_key_cons_ptr`.
pub fn consPtr(c: *Ctx, arch: core.Arch, element: TypeKey, count: u64, flags: core.TypeFlags) Error!TypeKey {
    return cons(c, .{ .arch = arch, .kind = .ptr, .flags = flags, .direct_key = element, .count = count });
}

/// `e_type_key_cons_meta_expr`.
pub fn consMetaExpr(c: *Ctx, key: TypeKey, expr: []const u8) Error!TypeKey {
    return cons(c, .{ .kind = .meta_expr, .direct_key = key, .name = expr });
}

/// `e_type_key_cons_meta_display_name`.
pub fn consMetaDisplayName(c: *Ctx, key: TypeKey, name: []const u8) Error!TypeKey {
    return cons(c, .{ .kind = .meta_display_name, .direct_key = key, .name = name });
}

/// `e_type_key_cons_meta_description`.
pub fn consMetaDescription(c: *Ctx, key: TypeKey, desc: []const u8) Error!TypeKey {
    return cons(c, .{ .kind = .meta_description, .direct_key = key, .name = desc });
}

/// `e_type_byte_size_from_key`.
pub fn byteSizeFromKey(c: *Ctx, key: TypeKey) u64 {
    return switch (key.kind) {
        .basic => TypeKind.fromInt(key.u32s[0]).basicByteSize(),
        .ext => if (c.rdiFromNum(key.u32s[2])) |p| p.element(.type_nodes, key.u32s[1]).byte_size else 0,
        .cons => if (c.cons_by_key.get(key)) |n| n.byte_size else 0,
        else => 0,
    };
}

test "basic keys of basic kinds, ext keys of others" {
    try std.testing.expect(ext(.s32, 7, 1).eql(basic(.s32)));
    try std.testing.expectEqual(core.TypeKeyKind.ext, ext(.@"struct", 7, 1).kind);
    try std.testing.expectEqual(TypeKind.@"union", kindFromKey(reg(.x64, 1)));
}
