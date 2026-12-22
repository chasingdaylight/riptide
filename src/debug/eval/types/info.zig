//! A type unpacked from its key: basic, constructed, from RDI, or a
//! register's. Ported from the RAD Debugger's `eval/eval_types.c`
//! (`e_push_type_from_key`) at d33d0a49 (MIT; Epic Games Tools).
// cspell:ignore irext lref rref udts

const std = @import("std");
const rstd = @import("rstd");
const core = @import("../core.zig");
const kinds = @import("kinds.zig");
const keys = @import("keys.zig");
const expr_ = @import("../expr.zig");
const Ctx = @import("../Ctx.zig");

const Allocator = std.mem.Allocator;
const TypeKey = core.TypeKey;
const Type = core.Type;
const Member = core.Member;
const rdi = rstd.rdi;

/// `arch_from_rdi_arch`.
pub fn archFromRdi(a: rdi.format.Arch) core.Arch {
    return switch (a) {
        .x64 => .x64,
        .x86 => .x86,
        else => .null,
    };
}

/// `e_push_type_from_key`: the type `key` names, made in `a`; `Type.nil`
/// where it names none.
pub fn pushTypeFromKey(c: *Ctx, a: Allocator, key: TypeKey) core.Error!*const Type {
    return switch (key.kind) {
        .basic => basicType(a, key),
        .cons => consType(c, a, key),
        .ext => extType(c, a, key),
        .reg => regType(c, a, key),
        .null => &Type.nil,
    };
}

fn basicType(a: Allocator, key: TypeKey) core.Error!*const Type {
    const kind = core.TypeKind.fromInt(key.u32s[0]);
    if (!kind.isBasic()) return &Type.nil;
    const t = try a.create(Type);
    t.* = .{ .kind = kind, .name = kind.basicString(), .byte_size = kind.basicByteSize() };
    return t;
}

fn consType(c: *Ctx, a: Allocator, key: TypeKey) core.Error!*const Type {
    const node = c.cons_by_key.get(key) orelse return &Type.nil;
    const p = &node.params;
    const t = try a.create(Type);
    t.* = .{
        .kind = keys.kindFromKey(node.key),
        .flags = p.flags,
        .name = try a.dupe(u8, p.name),
        .direct_type_key = p.direct_key,
        .count = p.count,
        .depth = p.depth,
        .arch = p.arch,
        .irext = p.irext,
        .access = p.access,
        .expand = p.expand,
        .byte_size = node.byte_size,
    };
    switch (t.kind) {
        .lens => {
            const args = try a.alloc(*core.Expr, @intCast(t.count));
            const src = p.args orelse &.{};
            for (args, 0..) |*d, i| d.* = if (i < src.len) try expr_.copy(a, src[i]) else core.expr_nil;
            t.args = args;
        },
        .@"struct", .@"union", .class => {
            const src: []const Member = p.members orelse &.{};
            const members = try a.dupe(Member, src[0..@min(src.len, t.count)]);
            for (members) |m| t.byte_size = @max(t.byte_size, m.off + keys.byteSizeFromKey(c, m.type_key));
            t.members = members;
        },
        .@"enum" => {
            const src: []const core.EnumVal = p.enum_vals orelse &.{};
            t.enum_vals = try a.dupe(core.EnumVal, src[0..@min(src.len, t.count)]);
        },
        else => {},
    }
    return t;
}

/// The key of type node `idx` of `p`, number `num`, where `idx` comes
/// before `self_idx` (RDI's type nodes are ordered so); zero otherwise.
fn keyBefore(p: *const rdi.Parsed, idx: u32, self_idx: u32, num: u32) TypeKey {
    if (idx >= self_idx) return .zero;
    return keys.ext(kinds.fromRdi(p.element(.type_nodes, idx).kind), idx, num);
}

fn extType(c: *Ctx, a: Allocator, key: TypeKey) core.Error!*const Type {
    const idx = key.u32s[1];
    const num = key.u32s[2];
    const p = c.rdiFromNum(num) orelse return &Type.nil;
    const arch = archFromRdi(p.element(.top_level_info, 0).arch);
    const ptr_size = arch.bitSize() / 8;
    const node = p.element(.type_nodes, idx);
    if (node.kind == .null) return &Type.nil;
    const kind = kinds.fromRdi(node.kind);
    const t = try a.create(Type);
    t.* = .{ .kind = kind, .arch = arch };
    if (node.kind.isRecord()) {
        const udt = p.element(.udts, node.udtIdx());
        const members = try a.alloc(Member, udt.member_count);
        for (members, 0..) |*d, i| {
            const src = p.element(.members, udt.member_first + i);
            d.* = .{
                .kind = kinds.memberKindFromRdi(src.kind),
                .type_key = keys.ext(kinds.fromRdi(p.element(.type_nodes, src.type_idx).kind), src.type_idx, num),
                .name = p.stringFromIdx(src.name_string_idx),
                .off = src.off,
            };
        }
        t.name = try rdi.local.fullyQualifiedType(a, p, node);
        t.byte_size = node.byte_size;
        t.count = members.len;
        t.members = members;
    } else if (node.kind == .@"enum") {
        const udt = p.element(.udts, node.udtIdx());
        const vals = try a.alloc(core.EnumVal, udt.member_count);
        for (vals, 0..) |*d, i| {
            const src = p.element(.enum_members, udt.member_first + i);
            d.* = .{ .name = p.stringFromIdx(src.name_string_idx), .val = src.val };
        }
        t.name = try rdi.local.fullyQualifiedType(a, p, node);
        t.byte_size = node.byte_size;
        t.count = vals.len;
        t.enum_vals = vals;
        t.direct_type_key = keyBefore(p, node.directTypeIdx(), idx, num);
    } else if (node.kind.isConstructed()) {
        const direct = keyBefore(p, node.directTypeIdx(), idx, num);
        const direct_size: u64 = if (node.directTypeIdx() < idx) p.element(.type_nodes, node.directTypeIdx()).byte_size else 0;
        t.direct_type_key = direct;
        switch (node.kind) {
            .modifier => {
                const F = rdi.types.TypeModifierFlags;
                if (node.flags & F.@"const" != 0) t.flags |= core.TypeFlag.@"const";
                if (node.flags & F.@"volatile" != 0) t.flags |= core.TypeFlag.@"volatile";
                if (node.flags & F.restrict != 0) t.flags |= core.TypeFlag.restrict;
                t.byte_size = direct_size;
            },
            .ptr, .lref, .rref => {
                t.byte_size = ptr_size;
                t.count = 1;
            },
            .array => {
                t.count = node.count();
                t.byte_size = direct_size * t.count;
            },
            .function, .method => {
                const run = p.idxRunFromFirstCount(node.paramIdxRunFirst(), node.count());
                if (run.len != node.count()) return &Type.nil;
                const params = try a.alloc(TypeKey, @intCast(run.len));
                @memset(params, .zero);
                for (params, 0..) |*d, i| {
                    const pi = run.get(i);
                    if (pi >= idx) break;
                    d.* = keys.ext(kinds.fromRdi(p.element(.type_nodes, pi).kind), pi, num);
                }
                t.byte_size = ptr_size;
                t.count = params.len;
                t.param_type_keys = params;
                // A method's direct type is its owner; its return type is
                // its first parameter.
                if (node.kind == .method) {
                    t.owner_type_key = direct;
                    t.direct_type_key = .zero;
                    if (params.len > 0) {
                        t.direct_type_key = params[0];
                        t.count -= 1;
                        t.param_type_keys = params[1..];
                    }
                }
            },
            .member_ptr => {
                t.byte_size = ptr_size;
                t.owner_type_key = keyBefore(p, node.ownerTypeIdx(), idx, num);
            },
            else => return &Type.nil,
        }
    } else if (node.kind == .alias) {
        t.name = try rdi.local.fullyQualifiedType(a, p, node);
        t.direct_type_key = keyBefore(p, node.directTypeIdx(), idx, num);
        if (node.directTypeIdx() < idx) t.byte_size = p.element(.type_nodes, node.directTypeIdx()).byte_size;
    } else if (node.kind == .bitfield) {
        t.direct_type_key = keyBefore(p, node.directTypeIdx(), idx, num);
        if (node.directTypeIdx() < idx) t.byte_size = p.element(.type_nodes, node.directTypeIdx()).byte_size;
        t.off = node.bitfieldOff();
        t.count = node.bitfieldSize();
    } else if (node.kind.isIncomplete()) {
        t.name = try rdi.local.fullyQualifiedType(a, p, node);
    } else {
        return &Type.nil;
    }
    return t;
}

/// The views of a register of each size: the whole as an integer, and
/// arrays of each lane width that divides it.
fn regType(c: *Ctx, a: Allocator, key: TypeKey) core.Error!*const Type {
    const arch: core.Arch = @fromBackingInt(@intCast(key.u32s[0]));
    const info = rstd.arch.infoFromArch(arch);
    const code = key.u32s[1];
    const n: u64 = if (code < info.ranges.len) info.ranges[code].len() else 0;
    const t = try a.create(Type);
    t.* = .{ .kind = .@"union", .name = try a.print("reg_{d}_bit", .{n * 8}), .byte_size = n, .arch = arch };
    var members: std.ArrayList(Member) = .empty;
    const exact = [_]struct { u64, []const u8, core.TypeKind }{
        .{ 16, "u128", .u128 }, .{ 8, "u64", .u64 }, .{ 4, "u32", .u32 }, .{ 2, "u16", .u16 }, .{ 1, "u8", .u8 },
    };
    for (exact) |e| if (n == e[0]) try members.append(a, .{ .kind = .data_field, .name = e[1], .type_key = keys.basic(e[2]) });
    const lanes = [_]struct { u64, []const u8, core.TypeKind, core.TypeFlags }{
        .{ 16, "u128s", .u128, 0 },
        .{ 8, "u64s", .u64, 0 },
        .{ 4, "u32s", .u32, 0 },
        .{ 2, "u16s", .u16, 0 },
        .{ 1, "u8s", .u8, core.TypeFlag.is_not_text },
        .{ 4, "f32s", .f32, 0 },
        .{ 8, "f64s", .f64, 0 },
    };
    for (lanes) |l| {
        if (n > l[0] and n % l[0] == 0) {
            try members.append(a, .{ .kind = .data_field, .name = l[1], .type_key = try keys.consArray(c, keys.basic(l[2]), n / l[0], l[3]) });
        }
    }
    t.count = members.items.len;
    t.members = members.items;
    return t;
}
