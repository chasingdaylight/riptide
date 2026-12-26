//! The built-in expansion hooks: the default (a struct's members, an
//! enum's values, a pointer's or array's elements), and the `rows`,
//! `omit`, `sequence` and `array` lenses. Ported from the RAD Debugger's
//! `eval/eval_types.c` ("(Built-In Type Hooks) Default Hooks" to the
//! `array` lens) and the default rule of `eval/eval_types.h` at d33d0a49
//! (MIT; Epic Games Tools).

const std = @import("std");
const core = @import("../core.zig");
const keys = @import("keys.zig");
const cache = @import("cache.zig");
const ops = @import("ops.zig");
const strings = @import("../strings.zig");
const bundles = @import("../bundles.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("../Ctx.zig");
const Error = core.Error;
const Eval = core.Eval;
const Range = core.Range;
const TypeExpandInfo = core.TypeExpandInfo;

/// An expansion rule with every hook set.
pub const Rule = struct {
    info: core.ExpandInfoFn,
    range: core.ExpandRangeFn,
    id_from_num: core.ExpandIdFromNumFn,
    num_from_id: core.ExpandNumFromIdFn,
};

/// `e_type_expand_rule__default`.
pub const default_rule: Rule = .{
    .info = &defaultInfo,
    .range = &defaultRange,
    .id_from_num = &identityIdFromNum,
    .num_from_id = &identityNumFromId,
};

/// `rule` with its null hooks the defaults, as `e_type_key_cons_` fills
/// them (and all of them where it has no `info`).
pub fn resolve(rule: core.TypeExpandRule) Rule {
    const info = rule.info orelse return default_rule;
    return .{
        .info = info,
        .range = rule.range orelse &defaultRange,
        .id_from_num = rule.id_from_num orelse &identityIdFromNum,
        .num_from_id = rule.num_from_id orelse &identityNumFromId,
    };
}

/// `e_expand_rule_from_type_key`, its hooks resolved.
pub fn ruleFromTypeKey(c: *Ctx, key: core.TypeKey) Error!Rule {
    return resolve(try ops.expandRuleFromTypeKey(c, key));
}

/// `e_eval_wrapf`.
fn wrapPrint(c: *Ctx, eval: Eval, comptime fmt: []const u8, args: anytype) Error!Eval {
    return bundles.evalWrap(c, eval, try std.fmt.allocPrint(c.arena(), fmt, args));
}

/// `E_TYPE_EXPAND_INFO_FUNCTION_DEF(default)`.
pub fn defaultInfo(c: *Ctx, a: Allocator, eval: Eval, filter: []const u8) Error!TypeExpandInfo {
    _ = a;
    const key = try ops.defaultExpansionTypeFromKey(c, eval.irtree.type_key);
    const kind = keys.kindFromKey(key);
    return switch (kind) {
        .@"struct", .class, .@"union" => .{ .expr_count = (try cache.dataMembersFiltered(c, key, filter)).len },
        .array, .ptr, .rref, .lref => .{ .expr_count = (try cache.typeFromKey(c, key)).count },
        .@"enum" => .{ .expr_count = (try cache.enumValsFiltered(c, key, filter)).len },
        else => .{},
    };
}

/// `E_TYPE_EXPAND_RANGE_FUNCTION_DEF(default)`.
pub fn defaultRange(c: *Ctx, a: Allocator, user_data: ?*anyopaque, eval: Eval, filter: []const u8, idx_range: Range, out: []Eval) Error!void {
    _ = a;
    _ = user_data;
    const key = try ops.defaultExpansionTypeFromKey(c, eval.irtree.type_key);
    switch (keys.kindFromKey(key)) {
        .@"struct", .class, .@"union" => {
            const members = try cache.dataMembersFiltered(c, key, filter);
            const read = idx_range.intersect(.{ .max = members.len });
            for (0..@intCast(read.len())) |i| {
                out[i] = try wrapPrint(c, eval, "$.{s}", .{members[@intCast(read.min + i)].name});
            }
        },
        .@"enum" => {
            const t = try cache.typeFromKey(c, key);
            const vals = try cache.enumValsFiltered(c, key, filter);
            const read = idx_range.intersect(.{ .max = vals.len });
            for (0..@intCast(read.len())) |i| {
                // `color_red` of `enum color` is `$.red`
                var suffix = vals[@intCast(read.min + i)].name;
                if (strings.matchSloppy(suffix, t.name)) {
                    suffix = suffix[@min(t.name.len, suffix.len)..];
                    if (strings.matchSloppy(suffix, "_")) suffix = suffix[@min(1, suffix.len)..];
                }
                out[i] = try wrapPrint(c, eval, "$.{s}", .{suffix});
            }
        },
        .ptr, .lref, .rref, .array, .set => {
            for (0..@intCast(idx_range.len())) |i| {
                out[i] = try wrapPrint(c, eval, "$[{d}]", .{idx_range.min + i});
            }
        },
        else => {},
    }
}

/// `E_TYPE_EXPAND_ID_FROM_NUM_FUNCTION_DEF(identity)`.
pub fn identityIdFromNum(user_data: ?*anyopaque, num: u64) u64 {
    _ = user_data;
    return num;
}

/// `E_TYPE_EXPAND_NUM_FROM_ID_FUNCTION_DEF(identity)`.
pub fn identityNumFromId(user_data: ?*anyopaque, id: u64) u64 {
    _ = user_data;
    return id;
}

/// `E_RowsAccel`: the evaluation of each of the lens's arguments.
const RowsAccel = struct { root_evals: []Eval };

/// `E_TYPE_EXPAND_INFO_FUNCTION_DEF(rows)`: one row per argument.
pub fn rowsInfo(c: *Ctx, a: Allocator, eval: Eval, filter: []const u8) Error!TypeExpandInfo {
    _ = filter;
    const t = try cache.typeFromKey(c, eval.irtree.type_key);
    const accel = try a.create(RowsAccel);
    accel.root_evals = try a.alloc(Eval, @intCast(t.count));
    _ = try bundles.parentKeyPush(c, eval.key);
    defer _ = bundles.parentKeyPop(c);
    const args = t.args orelse &.{};
    for (accel.root_evals, 0..) |*e, i| {
        e.* = if (i < args.len) try bundles.evalFromExpr(c, args[i]) else .nil;
    }
    return .{ .user_data = accel, .expr_count = t.count };
}

/// `E_TYPE_EXPAND_RANGE_FUNCTION_DEF(rows)`.
pub fn rowsRange(c: *Ctx, a: Allocator, user_data: ?*anyopaque, eval: Eval, filter: []const u8, idx_range: Range, out: []Eval) Error!void {
    _ = .{ c, a, eval, filter };
    const accel: *RowsAccel = @ptrCast(@alignCast(user_data orelse return));
    for (0..@intCast(idx_range.len())) |i| out[i] = accel.root_evals[@intCast(idx_range.min + i)];
}

/// What `omit` keeps: the names of the members not omitted.
const OmitExt = struct { names: [][]const u8 };

/// `E_TYPE_EXPAND_INFO_FUNCTION_DEF(omit)`: the expansion of the value
/// without lenses, less the members the arguments name.
pub fn omitInfo(c: *Ctx, a: Allocator, eval: Eval, filter: []const u8) Error!TypeExpandInfo {
    const t = try cache.typeFromKey(c, eval.irtree.type_key);
    const args = t.args orelse &.{};
    var allowed: std.ArrayList([]const u8) = .empty;
    const stripped = try bundles.evalWrap(c, eval, "q:raw($)");
    const rule = try ruleFromTypeKey(c, stripped.irtree.type_key);
    const info = try rule.info(c, a, stripped, filter);
    if (info.expr_count < 4096) {
        const children = try a.alloc(Eval, @intCast(info.expr_count));
        @memset(children, .nil);
        try rule.range(c, a, info.user_data, stripped, filter, .{ .max = info.expr_count }, children);
        for (children) |e| {
            if (e.expr.kind != .member_access) continue;
            const name = e.expr.first.next.string;
            var is_allowed = true;
            for (args[0..@min(args.len, @as(usize, @intCast(t.count)))]) |arg| {
                if (std.mem.eql(u8, arg.string, name)) {
                    is_allowed = false;
                    break;
                }
            }
            if (is_allowed) try allowed.append(a, try a.dupe(u8, name));
        }
    }
    const ext = try a.create(OmitExt);
    ext.names = allowed.items;
    return .{ .user_data = ext, .expr_count = ext.names.len };
}

/// `E_TYPE_EXPAND_RANGE_FUNCTION_DEF(omit)`.
pub fn omitRange(c: *Ctx, a: Allocator, user_data: ?*anyopaque, eval: Eval, filter: []const u8, idx_range: Range, out: []Eval) Error!void {
    _ = .{ a, filter };
    const ext: *OmitExt = @ptrCast(@alignCast(user_data orelse return));
    for (0..@intCast(idx_range.len())) |i| {
        const name = ext.names[@intCast(idx_range.min + i)];
        if (name.len != 0) out[i] = try wrapPrint(c, eval, "$.{s}", .{name});
    }
}

/// `E_TYPE_EXPAND_INFO_FUNCTION_DEF(sequence)`: as many rows as the value.
pub fn sequenceInfo(c: *Ctx, a: Allocator, eval: Eval, filter: []const u8) Error!TypeExpandInfo {
    _ = .{ a, filter };
    return .{ .expr_count = (try bundles.valueEvalFromEval(c, eval)).value.int };
}

/// `E_TYPE_EXPAND_RANGE_FUNCTION_DEF(sequence)`: the numbers themselves.
pub fn sequenceRange(c: *Ctx, a: Allocator, user_data: ?*anyopaque, eval: Eval, filter: []const u8, idx_range: Range, out: []Eval) Error!void {
    _ = .{ a, user_data, eval, filter };
    for (0..@intCast(idx_range.len())) |i| out[i] = try bundles.evalFromPrint(c, "{d}", .{idx_range.min + i});
}

/// `E_TYPE_EXPAND_INFO_FUNCTION_DEF(array)`: as many elements as the
/// first argument says, or one.
pub fn arrayInfo(c: *Ctx, a: Allocator, eval: Eval, filter: []const u8) Error!TypeExpandInfo {
    _ = .{ a, filter };
    const t = try cache.typeFromKey(c, eval.irtree.type_key);
    var count: u64 = 1;
    if (t.args) |args| {
        if (t.count > 0 and args.len > 0) count = try argValue(c, eval, args[0]);
    }
    return .{ .expr_count = count };
}

/// The number that a lens's argument is, in the scope of what it views.
pub fn argValue(c: *Ctx, eval: Eval, arg: *core.Expr) Error!u64 {
    _ = try bundles.parentKeyPush(c, eval.key);
    defer _ = bundles.parentKeyPop(c);
    const key = try bundles.keyFromExpr(c, arg);
    return (try bundles.valueEvalFromEval(c, try bundles.evalFromKey(c, key))).value.int;
}

/// `E_TYPE_EXPAND_RANGE_FUNCTION_DEF(array)`, and that of `slice` and
/// `list`: `$[i]` for each index.
pub fn indexRange(c: *Ctx, a: Allocator, user_data: ?*anyopaque, eval: Eval, filter: []const u8, idx_range: Range, out: []Eval) Error!void {
    _ = .{ a, user_data, filter };
    for (0..@intCast(idx_range.len())) |i| out[i] = try wrapPrint(c, eval, "$[{d}]", .{idx_range.min + i});
}
