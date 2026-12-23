//! A view's arguments, from the lens that names it: `bitmap(p, 4, 4,
//! fmt=bgra8)` has `w` first, `h` second and `fmt` by name. After
//! `rd_view_from_eval` (`src/raddbg/raddbg_core.c`: the arguments by name
//! or by their schema's order) and `rd_view_setting_u64_from_name`, commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const eval = @import("../../../debug/eval/__root__.zig");

const core = eval.core;
const keys = eval.types.keys;
const ops = eval.types.ops;

/// The lens named `name` among `type_key`'s, if it has one.
pub fn lensOf(c: *eval.Ctx, type_key: core.TypeKey, name: []const u8) core.Error!?*const core.Type {
    var k = try ops.unwrap(c, type_key, ops.Unwrap.meta);
    while (keys.kindFromKey(k) == .lens) : (k = try ops.unwrap(c, try ops.direct(c, k), ops.Unwrap.meta)) {
        const t = try eval.types.cache.typeFromKey(c, k);
        if (std.mem.eql(u8, t.name, name)) return t;
    }
    return null;
}

/// The argument `name=...` of `lens`, or else its `order`th unnamed one.
pub fn argOf(lens: *const core.Type, name: []const u8, order: ?usize) ?*core.Expr {
    const args = lens.args orelse return null;
    var unnamed: usize = 0;
    for (args) |arg| {
        if (arg.kind == .define) {
            if (std.mem.eql(u8, arg.first.string, name)) return arg.first.next;
            continue;
        }
        if (order) |o| if (o == unnamed) return arg;
        unnamed += 1;
    }
    return null;
}

/// `expr`'s value as an integer, its names those of `parent`'s members; 0
/// where it has none.
pub fn u64Of(c: *eval.Ctx, parent: core.Eval, expr: ?*core.Expr) core.Error!u64 {
    const e = expr orelse return 0;
    _ = try eval.bundles.parentKeyPush(c, parent.key);
    defer _ = eval.bundles.parentKeyPop(c);
    const v = try eval.bundles.valueEvalFromEval(c, try eval.bundles.evalFromExpr(c, e));
    if (v.msgs.max_kind != .null) return 0;
    return v.value.int;
}

/// A name given as an argument, as `bgra8` in `fmt=bgra8`.
pub fn nameOf(expr: ?*core.Expr) []const u8 {
    const e = expr orelse return "";
    return e.string;
}
