//! The evaluation cache: keys for expression strings under a parent key,
//! each key's bundle of stages (parse, IR tree, bytecode, interpretation)
//! made as they are asked for, and what is read off an evaluation (its
//! value, its full expression, its range). Ported from the RAD Debugger's
//! `eval/eval_core.c` ("Cache Accessing Functions", "Key Extension
//! Functions", "Eval Info Extraction") and the helper macros of
//! `eval/eval_core.h` at d33d0a49 (MIT; Epic Games Tools).

const std = @import("std");
const core = @import("core.zig");
const parse_ = @import("parse.zig");
const expr_ = @import("expr.zig");
const gen = @import("ir/gen.zig");
const lower = @import("ir/lower.zig");
const interpret_ = @import("interpret.zig");
const keys = @import("types/keys.zig");
const kinds = @import("types/kinds.zig");
const ops = @import("types/ops.zig");
const cache = @import("types/cache.zig");

const unknown_bytes = @import("unknown_bytes.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("Ctx.zig");
const Bundle = Ctx.Bundle;
const BundleFlag = Ctx.BundleFlag;
const Key = core.Key;
const Eval = core.Eval;
const Error = core.Error;

/// `e_parent_key_push`: the previous top.
pub fn parentKeyPush(c: *Ctx, key: Key) Error!Key {
    const top: Key = if (c.parent_keys.items.len != 0) c.parent_keys.items[c.parent_keys.items.len - 1] else .{};
    try c.parent_keys.append(c.arena(), key);
    return top;
}

/// `e_parent_key_pop`.
pub fn parentKeyPop(c: *Ctx) Key {
    return c.parent_keys.pop() orelse .{};
}

fn topParent(c: *const Ctx) Key {
    return if (c.parent_keys.items.len != 0) c.parent_keys.items[c.parent_keys.items.len - 1] else .{};
}

/// `e_key_from_string`: the key of `string` under the top parent key; a
/// new one where the old one's space has changed since it was read.
pub fn keyFromString(c: *Ctx, string: []const u8) Error!Key {
    const a = c.arena();
    const parent = topParent(c);
    const gop = try c.bundles_by_string.getOrPut(a, .{ .parent = parent.u64, .string = string });
    if (!gop.found_existing) {
        gop.key_ptr.string = try a.dupe(u8, string);
        gop.value_ptr.* = .empty;
    }
    for (gop.value_ptr.items) |b| {
        if (b.interpretation.space.kind == core.SpaceKind.null_kind or c.spaceGen(b.interpretation.space) == b.space_gen) return b.key;
    }
    c.key_id_gen += 1;
    const b = try a.create(Bundle);
    b.* = .{ .key = .{ .u64 = c.key_id_gen }, .parent_key = parent, .string = gop.key_ptr.string };
    try gop.value_ptr.append(a, b);
    try c.bundles_by_key.put(a, b.key.u64, b);
    return b.key;
}

/// `e_key_from_stringf`.
pub fn keyFromPrint(c: *Ctx, comptime fmt: []const u8, args: anytype) Error!Key {
    return keyFromString(c, try c.arena().print(fmt, args));
}

/// `e_key_from_expr`.
pub fn keyFromExpr(c: *Ctx, expr: *core.Expr) Error!Key {
    return keyFromString(c, try expr_.toString(c, c.arena(), expr, ""));
}

/// `e_cache_bundle_from_key`: `Ctx.bundle_nil` for an unknown key.
pub fn bundleFromKey(c: *const Ctx, key: Key) *Bundle {
    return c.bundles_by_key.get(key.u64) orelse &Ctx.bundle_nil;
}

/// `e_parse_from_bundle`.
pub fn parseFromBundle(c: *Ctx, b: *Bundle) Error!core.Parse {
    if (b != &Ctx.bundle_nil and b.flags & BundleFlag.parse == 0) {
        b.flags |= BundleFlag.parse;
        b.parse = try parse_.fromString(c, c.arena(), b.string);
        var msgs = try b.parse.msgs.copy(c.arena());
        b.msgs.concatInPlace(&msgs);
    }
    return b.parse;
}

/// `e_irtree_from_bundle`: under the parent key's tree.
pub fn irtreeFromBundle(c: *Ctx, b: *Bundle) Error!core.IrTreeAndType {
    if (b != &Ctx.bundle_nil and b.flags & BundleFlag.irtree == 0) {
        b.flags |= BundleFlag.irtree;
        const parent = try irtreeFromBundle(c, bundleFromKey(c, b.parent_key));
        const p = try parseFromBundle(c, b);
        b.irtree = try gen.irtreeAndTypeFromExpr(c, c.arena(), &parent, gen.default_rule, false, false, p.expr);
        var msgs = try b.irtree.msgs.copy(c.arena());
        b.msgs.concatInPlace(&msgs);
    }
    return b.irtree;
}

/// `e_bytecode_from_bundle`.
pub fn bytecodeFromBundle(c: *Ctx, b: *Bundle) Error![]const u8 {
    if (b != &Ctx.bundle_nil and b.flags & BundleFlag.bytecode == 0) {
        b.flags |= BundleFlag.bytecode;
        const irtree = try irtreeFromBundle(c, b);
        const oplist = try lower.fromIrtree(c, c.arena(), irtree.root);
        b.bytecode = try lower.bytecodeFromOplist(c.arena(), &oplist);
    }
    return b.bytecode;
}

/// `e_interpretation_from_bundle`: a failed interpretation's message added.
pub fn interpretationFromBundle(c: *Ctx, b: *Bundle) Error!core.Interpretation {
    if (b != &Ctx.bundle_nil and b.flags & BundleFlag.interpret == 0) {
        b.flags |= BundleFlag.interpret;
        const bytecode = try bytecodeFromBundle(c, b);
        var interp = try interpret_.interpret(c, bytecode);
        if (interp.code == .good and interp.unknown & try shownBytes(c, b.irtree) != 0) interp.code = .unknown_value;
        if (interp.code != .good) try b.msgs.push(c.arena(), .interpretation_error, .{}, interp.code.displayString());
        b.interpretation = interp;
        b.space_gen = c.spaceGen(interp.space);
    }
    return b.interpretation;
}

/// The bytes of the value of `irtree` that its own text shows, one bit for
/// each: none of a record or an array, whose parts are each evaluated.
fn shownBytes(c: *Ctx, irtree: core.IrTreeAndType) Error!u64 {
    if (irtree.mode != .value) return unknown_bytes.low(@sizeOf(u64));
    const type_key = try ops.unwrap(c, irtree.type_key, ops.Unwrap.all_decorative);
    switch (keys.kindFromKey(type_key)) {
        .@"struct", .@"union", .class, .array => return 0,
        .bitfield => {
            const t = try cache.typeFromKey(c, type_key);
            return unknown_bytes.low((t.off + t.count + 7) / 8) & ~unknown_bytes.low(t.off / 8);
        },
        else => return unknown_bytes.low(keys.byteSizeFromKey(c, type_key)),
    }
}

/// `e_irtree_from_key`.
pub fn irtreeFromKey(c: *Ctx, key: Key) Error!core.IrTreeAndType {
    return irtreeFromBundle(c, bundleFromKey(c, key));
}

/// `e_full_expr_string_from_key`: the string with each parent's applied
/// for its `$`, from the oldest ancestor down.
pub fn fullExprStringFromKey(c: *Ctx, a: Allocator, key: Key) Error![]const u8 {
    const b = bundleFromKey(c, key);
    if (b.parent_key.eql(.{})) return a.dupe(u8, b.string);
    var chain: std.ArrayList(*Bundle) = .empty;
    defer chain.deinit(a);
    try chain.append(a, b);
    var t = b;
    while (!t.parent_key.eql(.{}) and chain.items.len < 4096) {
        t = bundleFromKey(c, t.parent_key);
        try chain.insert(a, 0, t);
    }
    var parent_string: []const u8 = "";
    for (chain.items) |link| {
        const p = try parseFromBundle(c, link);
        parent_string = try expr_.toString(c, a, p.expr, parent_string);
    }
    return parent_string;
}

/// `e_eval_from_bundle`.
pub fn evalFromBundle(c: *Ctx, b: *Bundle) Error!Eval {
    var eval: Eval = .{
        .key = b.key,
        .parent_key = b.parent_key,
        .string = b.string,
        .expr = (try parseFromBundle(c, b)).expr,
        .irtree = try irtreeFromBundle(c, b),
        .bytecode = try bytecodeFromBundle(c, b),
    };
    const interp = try interpretationFromBundle(c, b);
    eval.msgs = b.msgs;
    eval.code = interp.code;
    eval.value = interp.value;
    eval.space = interp.space;
    eval.inferred = interp.inferred;
    eval.unknown = interp.unknown;
    return eval;
}

/// `e_eval_from_key`.
pub fn evalFromKey(c: *Ctx, key: Key) Error!Eval {
    return evalFromBundle(c, bundleFromKey(c, key));
}

/// `e_eval_from_string`.
pub fn evalFromString(c: *Ctx, string: []const u8) Error!Eval {
    return evalFromKey(c, try keyFromString(c, string));
}

/// `e_eval_from_stringf`.
pub fn evalFromPrint(c: *Ctx, comptime fmt: []const u8, args: anytype) Error!Eval {
    return evalFromKey(c, try keyFromPrint(c, fmt, args));
}

/// `e_eval_from_expr`.
pub fn evalFromExpr(c: *Ctx, expr: *core.Expr) Error!Eval {
    return evalFromKey(c, try keyFromExpr(c, expr));
}

/// `e_parse_from_string`: through the cache.
pub fn parseFromString(c: *Ctx, string: []const u8) Error!core.Parse {
    return parseFromBundle(c, bundleFromKey(c, try keyFromString(c, string)));
}

/// `e_value_eval_from_eval`: an offset read as its value (bitfields
/// shifted and masked, small signed integers sign-extended); an array's
/// offset is its value. The reference leaves the bitfield of a value, a
/// member of a record that has no place, as it is.
pub fn valueEvalFromEval(c: *Ctx, eval_in: Eval) Error!Eval {
    var eval = eval_in;
    if (eval.irtree.mode == .null) return eval;
    const type_key = try ops.unwrap(c, eval.irtree.type_key, ops.Unwrap.all_decorative);
    const kind = keys.kindFromKey(type_key);
    if (eval.irtree.mode == .value) {
        if (kind == .bitfield) try takeBits(c, &eval, type_key);
        return eval;
    }
    if (kind == .array) {
        eval.irtree.mode = .value;
        return eval;
    }
    const size = keys.byteSizeFromKey(c, type_key);
    const addr = eval.value.int;
    eval.value = .zero;
    if (type_key.isZero() or size > @sizeOf(core.Value)) return eval;
    if (!c.spaceRead(eval.space, eval.value.bytes[0..@intCast(size)], null, .{ .min = addr, .max = addr +% size })) return eval;
    eval.irtree.mode = .value;
    if (kind == .bitfield and size <= @sizeOf(u64)) try takeBits(c, &eval, type_key);
    switch (kind) {
        .char8, .s8 => eval.value.sint = @as(i8, @bitCast(eval.value.bytes[0])),
        .char16, .s16 => eval.value.sint = std.mem.readInt(i16, eval.value.bytes[0..2], .little),
        .char32, .s32 => eval.value.sint = std.mem.readInt(i32, eval.value.bytes[0..4], .little),
        else => {},
    }
    return eval;
}

/// The bits of `eval`'s value that its bitfield is, as the number they are.
fn takeBits(c: *Ctx, eval: *Eval, type_key: core.TypeKey) Error!void {
    const t = try cache.typeFromKey(c, type_key);
    const mask = if (t.count < 64) (@as(u64, 1) << @intCast(t.count)) - 1 else ~@as(u64, 0);
    eval.value.int = if (t.off < 64) eval.value.int >> @intCast(t.off) else 0;
    eval.value.int &= mask;
    eval.irtree.type_key = t.direct_type_key;
}

/// `e_value_from_string`.
pub fn valueFromString(c: *Ctx, string: []const u8) Error!core.Value {
    return (try valueEvalFromEval(c, try evalFromString(c, string))).value;
}

/// `e_id_from_string`: a number for `string`, the same each time.
pub fn idFromString(c: *Ctx, string: []const u8) Error!u64 {
    if (c.id_from_string.get(string)) |id| return id;
    const a = c.arena();
    c.string_id_gen += 1;
    const id = c.string_id_gen;
    const copy = try a.dupe(u8, string);
    try c.id_from_string.put(a, copy, id);
    try c.string_from_id.put(a, id, copy);
    return id;
}

/// `e_string_from_id`.
pub fn stringFromId(c: *const Ctx, id: u64) []const u8 {
    return c.string_from_id.get(id) orelse "";
}

/// `e_key_wrap`: the key of `string` with `key` as its parent.
pub fn keyWrap(c: *Ctx, key: Key, string: []const u8) Error!Key {
    _ = try parentKeyPush(c, key);
    defer _ = parentKeyPop(c);
    return keyFromString(c, string);
}

/// `e_key_wrapf`.
pub fn keyWrapPrint(c: *Ctx, key: Key, comptime fmt: []const u8, args: anytype) Error!Key {
    return keyWrap(c, key, try c.arena().print(fmt, args));
}

/// `e_eval_wrap`.
pub fn evalWrap(c: *Ctx, eval: Eval, string: []const u8) Error!Eval {
    return evalFromKey(c, try keyWrap(c, eval.key, string));
}

/// `e_range_from_eval`: where the evaluation's bytes are; a pointer's
/// target if it is larger than 8 bytes, else 16 KB from a pointer's value.
/// Null for a record or an array that has no place.
pub fn rangeFromEval(c: *Ctx, eval: Eval) Error!?core.Range {
    var base_off_eval = eval;
    const unwrapped = try ops.unwrap(c, eval.irtree.type_key, ops.Unwrap.all_decorative);
    if (eval.irtree.mode == .value) switch (keys.kindFromKey(unwrapped)) {
        .@"struct", .@"union", .class, .array => return null,
        else => {},
    };
    if (kinds.isPointerOrRef(keys.kindFromKey(unwrapped))) base_off_eval = try valueEvalFromEval(c, base_off_eval);
    const base = base_off_eval.value.int;
    var size: u64 = 16 * 1024;
    if (keys.kindFromKey(unwrapped) == .ptr) {
        const ptee = try evalWrap(c, eval, "*$");
        const ptee_size = keys.byteSizeFromKey(c, ptee.irtree.type_key);
        if (ptee_size > 8) size = ptee_size;
    } else if (eval.irtree.mode == .offset) {
        size = keys.byteSizeFromKey(c, unwrapped);
    }
    return .{ .min = base, .max = base +% size };
}
