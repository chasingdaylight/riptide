//! Walking and comparing type keys: direct and owner types, promotion,
//! unwrapping, structural matching, the type an expansion follows, and
//! the expansion rule of a type. Ported from the RAD Debugger's
//! `eval/eval_types.c` ("type key traversal", "type comparisons",
//! `e_default_expansion_type_from_key`, `e_expand_rule_from_type_key`) at
//! d33d0a49 (MIT; Epic Games Tools).
// cspell:ignore lref rref

const std = @import("std");
const core = @import("../core.zig");
const keys = @import("keys.zig");
const kinds = @import("kinds.zig");
const cache = @import("cache.zig");
const Ctx = @import("../Ctx.zig");

const TypeKey = core.TypeKey;
const Error = core.Error;

/// `E_TypeUnwrapFlags`: what `unwrap` looks through.
pub const UnwrapFlags = u32;
pub const Unwrap = struct {
    pub const modifiers: UnwrapFlags = 1 << 0;
    pub const pointers: UnwrapFlags = 1 << 1;
    pub const lenses: UnwrapFlags = 1 << 2;
    pub const meta: UnwrapFlags = 1 << 3;
    pub const enums: UnwrapFlags = 1 << 4;
    pub const aliases: UnwrapFlags = 1 << 5;
    pub const bitfields: UnwrapFlags = 1 << 6;
    pub const all: UnwrapFlags = 0xffffffff;
    pub const all_decorative: UnwrapFlags = all & ~(pointers | bitfields);
};

/// `e_type_key_direct`.
pub fn direct(c: *Ctx, key: TypeKey) Error!TypeKey {
    return switch (key.kind) {
        .ext, .cons => (try cache.typeFromKey(c, key)).direct_type_key,
        else => .zero,
    };
}

/// `e_type_key_owner`.
pub fn owner(c: *Ctx, key: TypeKey) Error!TypeKey {
    return switch (key.kind) {
        .ext, .cons => (try cache.typeFromKey(c, key)).owner_type_key,
        else => .zero,
    };
}

/// `e_type_key_promote`: small integers and `bool` to `int`.
pub fn promote(key: TypeKey) TypeKey {
    return switch (keys.kindFromKey(key)) {
        .bool, .s8, .s16, .u8, .u16 => keys.basic(.s32),
        else => key,
    };
}

/// `e_type_key_unwrap`: `key` with what `flags` names looked through, and
/// at most one level of pointer or array.
pub fn unwrap(c: *Ctx, key: TypeKey, flags: UnwrapFlags) Error!TypeKey {
    var result = key;
    var did_ptr = false;
    while (true) {
        const done = switch (keys.kindFromKey(result)) {
            .modifier => flags & Unwrap.modifiers == 0,
            .lens => flags & Unwrap.lenses == 0,
            .meta_display_name, .meta_description, .meta_expr => flags & Unwrap.meta == 0,
            .@"enum" => flags & Unwrap.enums == 0,
            .alias => flags & Unwrap.aliases == 0,
            .bitfield => flags & Unwrap.bitfields == 0,
            .array, .ptr, .rref, .lref, .member_ptr => blk: {
                const d = did_ptr or flags & Unwrap.pointers == 0;
                did_ptr = true;
                break :blk d;
            },
            else => true,
        };
        if (done) break;
        result = try direct(c, result);
    }
    return result;
}

fn paramsMatch(c: *Ctx, l: *const core.Type, r: *const core.Type) Error!bool {
    const lp = l.param_type_keys orelse &.{};
    const rp = r.param_type_keys orelse &.{};
    for (0..@intCast(l.count)) |i| {
        const lk = if (i < lp.len) lp[i] else TypeKey.zero;
        const rk = if (i < rp.len) rp[i] else TypeKey.zero;
        if (!try match(c, lk, rk)) return false;
    }
    return true;
}

/// `e_type_match`: whether `l` and `r` are the same type, decoration
/// aside, by key or by content.
pub fn match(c: *Ctx, l: TypeKey, r: TypeKey) Error!bool {
    const lu = try unwrap(c, l, Unwrap.all_decorative);
    const ru = try unwrap(c, r, Unwrap.all_decorative);
    if (lu.eql(ru)) return true;
    const luk = keys.kindFromKey(lu);
    if (luk != keys.kindFromKey(ru)) return false;
    switch (luk) {
        .ptr, .lref, .rref => return match(c, try direct(c, lu), try direct(c, ru)),
        .member_ptr => return try match(c, try direct(c, lu), try direct(c, ru)) and try match(c, try owner(c, lu), try owner(c, ru)),
        .array => {
            const lt = try cache.typeFromKey(c, l);
            const rt = try cache.typeFromKey(c, r);
            return lt.count == rt.count and try match(c, lt.direct_type_key, rt.direct_type_key);
        },
        .function => {
            const lt = try cache.typeFromKey(c, l);
            const rt = try cache.typeFromKey(c, r);
            if (lt.count != rt.count or !try match(c, lt.direct_type_key, rt.direct_type_key)) return false;
            return paramsMatch(c, lt, rt);
        },
        .method => {
            const lt = try cache.typeFromKey(c, l);
            const rt = try cache.typeFromKey(c, r);
            if (lt.count != rt.count or !try match(c, lt.direct_type_key, rt.direct_type_key) or
                !try match(c, lt.owner_type_key, rt.owner_type_key)) return false;
            return paramsMatch(c, lt, rt);
        },
        else => return kinds.isBasicOrEnum(luk),
    }
}

/// `e_default_expansion_type_from_key`: the type in `root`'s chain that
/// its default expansion follows (a struct, enum or array, or a pointer
/// to many, or a pointer behind a pointer); zero where there is none.
pub fn defaultExpansionTypeFromKey(c: *Ctx, root: TypeKey) Error!TypeKey {
    var result: TypeKey = .zero;
    var hit_1ptr = false;
    var key = root;
    while (!key.isZero()) : (key = try direct(c, key)) {
        var done = true;
        const kind = keys.kindFromKey(key);
        if (kinds.isPointerOrRef(kind)) {
            const t = try cache.typeFromKey(c, key);
            if (!t.direct_type_key.eql(keys.basic(.void))) {
                if (t.count == 1 and hit_1ptr) {
                    result = key;
                } else if (t.count == 1) {
                    hit_1ptr = true;
                    done = false;
                } else if (t.count > 1) {
                    result = key;
                }
            }
        } else if (kind == .lens or kind == .modifier or kind == .alias or kind.isMeta()) {
            done = false;
        } else if (kind == .@"struct" or kind == .@"union" or kind == .class or kind == .set or kind == .@"enum" or kind == .array) {
            result = key;
        }
        if (done) break;
    }
    return result;
}

/// `e_expand_rule_from_type_key`: the expansion rule of `key`, its own or
/// a lens's along its chain; the default rule (every hook null) where
/// none has one.
pub fn expandRuleFromTypeKey(c: *Ctx, key: TypeKey) Error!core.TypeExpandRule {
    var rule: core.TypeExpandRule = .{};
    const t = try cache.typeFromKey(c, try unwrap(c, key, Unwrap.meta));
    if (t.expand.info != null) rule = t.expand;
    var lens = t;
    while (lens.kind == .lens or lens.kind == .set) {
        if (lens.expand.info != null) return lens.expand;
        lens = try cache.typeFromKey(c, try unwrap(c, lens.direct_type_key, Unwrap.meta));
    }
    return rule;
}
