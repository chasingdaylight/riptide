//! The evaluator's name maps: names to numbers (registers, locals,
//! members, modules), names to expressions (macros), names to type keys,
//! and type names and patterns to the hooks applied to their values.
//! Ported from the RAD Debugger's `eval/eval_core.c` ("Map Functions") at
//! d33d0a49 (MIT; Epic Games Tools).

const std = @import("std");
const core = @import("core.zig");
const parse = @import("parse.zig");
const type_string = @import("types/string.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("Ctx.zig");
const Expr = core.Expr;
const TypeKey = core.TypeKey;

/// The characters `str8_skip_chop_whitespace` trims.
pub const whitespace = " \t\r\n\x0b\x0c";

/// `E_String2NumMap`: each name's numbers, in the order they came; a name
/// and number pair is kept once.
pub const NumMap = struct {
    pub const Node = struct { string: []const u8, num: u64 };

    nums: std.StringHashMapUnmanaged(std.ArrayList(u64)) = .empty,
    order: std.ArrayList(Node) = .empty,

    /// `e_string2num_map_nil`.
    pub const nil: NumMap = .{};

    /// `e_string2num_map_insert`: an empty name is not inserted.
    pub fn insert(m: *NumMap, a: Allocator, string: []const u8, num: u64) Allocator.Error!void {
        if (string.len == 0) return;
        const gop = try m.nums.getOrPut(a, string);
        if (!gop.found_existing) {
            gop.key_ptr.* = try a.dupe(u8, string);
            gop.value_ptr.* = .empty;
        } else if (std.mem.findScalar(u64, gop.value_ptr.items, num) != null) return;
        try gop.value_ptr.append(a, num);
        try m.order.append(a, .{ .string = gop.key_ptr.*, .num = num });
    }

    /// `e_num_from_string`: the name's first number, or 0.
    pub fn get(m: *const NumMap, string: []const u8) u64 {
        const list = m.nums.get(string) orelse return 0;
        return if (list.items.len != 0) list.items[0] else 0;
    }

    /// `e_string2num_map_node_array_from_map`.
    pub fn nodes(m: *const NumMap) []const Node {
        return m.order.items;
    }

    /// `e_string2num_map_node_array_sort__in_place`: by number, ascending.
    pub fn sortByNum(array: []Node) void {
        std.mem.sort(Node, array, {}, lessNum);
    }

    fn lessNum(_: void, l: Node, r: Node) bool {
        return l.num < r.num;
    }
};

/// `E_String2ExprMap`: macros, each poisoned while it is being expanded.
pub const ExprMap = struct {
    pub const Node = struct { expr: *Expr, poison_count: u64 = 0 };

    map: std.StringHashMapUnmanaged(*Node) = .empty,

    /// `e_string2expr_map_insert`: the first expression of a name stays.
    pub fn insert(m: *ExprMap, a: Allocator, string: []const u8, expr: *Expr) Allocator.Error!void {
        const gop = try m.map.getOrPut(a, string);
        if (gop.found_existing) return;
        gop.key_ptr.* = try a.dupe(u8, string);
        const node = try a.create(Node);
        node.* = .{ .expr = expr };
        gop.value_ptr.* = node;
    }

    /// `e_string2expr_map_inc_poison`.
    pub fn incPoison(m: *ExprMap, string: []const u8) void {
        if (m.map.get(string)) |n| n.poison_count += 1;
    }

    /// `e_string2expr_map_dec_poison`.
    pub fn decPoison(m: *ExprMap, string: []const u8) void {
        if (m.map.get(string)) |n| n.poison_count -|= 1;
    }

    /// `e_string2expr_map_lookup`: nil for a missing or poisoned name.
    pub fn lookup(m: *const ExprMap, string: []const u8) *Expr {
        const n = m.map.get(string) orelse return core.expr_nil;
        return if (n.poison_count == 0) n.expr else core.expr_nil;
    }
};

/// `E_String2TypeKeyMap`: the first key of a name wins.
pub const TypeKeyMap = struct {
    map: std.StringHashMapUnmanaged(TypeKey) = .empty,

    /// `e_string2typekey_map_insert`.
    pub fn insert(m: *TypeKeyMap, a: Allocator, string: []const u8, key: TypeKey) Allocator.Error!void {
        const gop = try m.map.getOrPut(a, string);
        if (gop.found_existing) return;
        gop.key_ptr.* = try a.dupe(u8, string);
        gop.value_ptr.* = key;
    }

    /// `e_string2typekey_map_lookup`.
    pub fn lookup(m: *const TypeKeyMap, string: []const u8) TypeKey {
        return m.map.get(string) orelse .{};
    }
};

/// `E_PatternPart`: literal text, or a wildcard (empty `string`) that
/// may name what it matched.
pub const PatternPart = struct {
    string: []const u8 = "",
    wildcard_inst_names: []const []const u8 = &.{},
};

/// `E_AutoHookWildcardInst`: what a named wildcard matched.
pub const AutoHookWildcardInst = struct {
    name: []const u8 = "",
    inst_expr: *Expr = core.expr_nil,
};

/// `E_AutoHookMatch`: a hook's expression, and its wildcards' instances.
pub const AutoHookMatch = struct {
    expr: *Expr = core.expr_nil,
    wildcard_insts: []const AutoHookWildcardInst = &.{},
};

/// `E_AutoHookNode`.
pub const AutoHookNode = struct {
    type_string: []const u8 = "",
    type_pattern: []const PatternPart = &.{},
    expr_string: []const u8 = "",
};

/// `E_AutoHookParams`.
pub const AutoHookParams = struct {
    type_key: TypeKey = .{},
    type_pattern: []const u8 = "",
    tag_expr_string: []const u8 = "",
};

/// `E_AutoHookMap`: hooks by exact type name, then by pattern.
pub const AutoHookMap = struct {
    exact: std.StringHashMapUnmanaged(std.ArrayList(*AutoHookNode)) = .empty,
    patterns: std.ArrayList(*AutoHookNode) = .empty,
    /// The hook expression of a type that no name or pattern matched, or
    /// null; not the reference's (`zig_types.zig`).
    fallback: ?*const fn (c: *Ctx, a: Allocator, type_key: TypeKey) core.Error!?[]const u8 = null,

    /// `e_auto_hook_map_insert_new_`: a pattern that names a type is
    /// keyed by that type's name; others are matched part by part, `?`
    /// matching anything and `?{a, b}` naming what it matched.
    pub fn insert(m: *AutoHookMap, c: *Ctx, a: Allocator, params: AutoHookParams) core.Error!void {
        var type_key = params.type_key;
        if (params.type_pattern.len != 0) {
            const p = try parse.fromString(c, a, params.type_pattern);
            type_key = try parse.typeKeyFromExpr(c, p.expr);
        }

        var parts: std.ArrayList(PatternPart) = .empty;
        if (type_key.isZero()) {
            const pat = params.type_pattern;
            var start: usize = 0;
            var off: usize = 0;
            while (off <= pat.len) : (off += 1) {
                const byte: u8 = if (off < pat.len) pat[off] else 0;
                if (byte == 0 or byte == '?') {
                    if (off > start) try parts.append(a, .{ .string = pat[start..off] });
                }
                if (byte == '?') {
                    var part: PatternPart = .{};
                    if (off + 1 < pat.len and pat[off + 1] == '{') {
                        off += 2;
                        const rest = pat[@min(off, pat.len)..];
                        const names_string = rest[0..(std.mem.find(u8, rest, "}") orelse rest.len)];
                        if (names_string.len != 0) {
                            var names: std.ArrayList([]const u8) = .empty;
                            var it = std.mem.splitScalar(u8, names_string, ',');
                            while (it.next()) |n| {
                                if (n.len != 0) try names.append(a, std.mem.trim(u8, n, whitespace));
                            }
                            part.wildcard_inst_names = names.items;
                            off += names_string.len;
                        }
                    }
                    try parts.append(a, part);
                    start = off + 1;
                }
            }
        }

        if (type_key.isZero() and parts.items.len == 0) return;
        const node = try a.create(AutoHookNode);
        node.* = .{
            .type_string = std.mem.trim(u8, try type_string.fromKey(c, a, type_key), whitespace),
            .type_pattern = parts.items,
            .expr_string = try a.dupe(u8, params.tag_expr_string),
        };
        if (!type_key.isZero()) {
            const gop = try m.exact.getOrPut(a, node.type_string);
            if (!gop.found_existing) gop.value_ptr.* = .empty;
            try gop.value_ptr.append(a, node);
        } else {
            try m.patterns.append(a, node);
        }
    }
};
