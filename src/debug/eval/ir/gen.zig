//! Expressions to IR trees and types: the driver of the generation, which
//! runs each expression's generator, then the chained lenses, the type's
//! IR extension, the virtual table's resolution, and the auto hooks of
//! the type, each hook another task over the result. Ported from the RAD
//! Debugger's `eval/eval_ir.c` (`e_push_irtree_and_type_from_expr`,
//! `eval/eval_ir.h`'s identifier resolution rules) at d33d0a49 (MIT; Epic
//! Games Tools).
// cspell:ignore irext irtree oplist ptee vaddr voff grtr symbolof udts unpoison unpoisoned

const std = @import("std");
const rstd = @import("rstd");
const core = @import("../core.zig");
const build = @import("build.zig");
const lower = @import("lower.zig");
const keys = @import("../types/keys.zig");
const kinds = @import("../types/kinds.zig");
const ops = @import("../types/ops.zig");
const cache = @import("../types/cache.zig");
const hooks = @import("../hooks.zig");
const maps = @import("../maps.zig");
const interpret_ = @import("../interpret.zig");
const gen_access = @import("gen_access.zig");
const gen_ops = @import("gen_ops.zig");
const gen_call = @import("gen_call.zig");
const gen_leaf = @import("gen_leaf.zig");
const gen_ident = @import("gen_ident.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("../Ctx.zig");
const Expr = core.Expr;
const IrTreeAndType = core.IrTreeAndType;
const TypeKey = core.TypeKey;
const Unwrap = ops.Unwrap;
const Error = core.Error;
const rdi_format = rstd.rdi.format;

/// `E_IdentifierResolutionPath`.
pub const Path = enum {
    wildcard_inst,
    parent_expr,
    parent_expr_member,
    implicit_this_member,
    local,
    debug_info_match,
    built_in_constants,
    built_in_types,
    registers,
    macros,
};

/// `e_default_identifier_resolution_rule`.
pub const default_rule: []const Path = &.{ .wildcard_inst, .parent_expr, .parent_expr_member, .implicit_this_member, .local, .built_in_constants, .built_in_types, .debug_info_match, .registers, .macros };
/// `e_callable_identifier_resolution_rule`: macros first.
pub const callable_rule: []const Path = &.{ .macros, .wildcard_inst, .parent_expr, .parent_expr_member, .implicit_this_member, .local, .built_in_constants, .built_in_types, .debug_info_match, .registers };

/// What one expression's generator is given: the generation's settings,
/// the result it writes (which keeps what an earlier task left), and the
/// lenses members and elements inherit.
pub const Gen = struct {
    c: *Ctx,
    a: Allocator,
    parent: ?*const IrTreeAndType,
    /// The result an auto hook's task is over; null for the first task.
    overridden: ?*const IrTreeAndType,
    rule: []const Path,
    disallow_autohooks: bool,
    disallow_chained_fastpaths: bool,
    inherited_lenses: *std.ArrayList(TypeKey),

    /// A subexpression's tree, under the same parent.
    pub fn sub(g: *const Gen, rule: []const Path, disallow_autohooks: bool, disallow_chained_fastpaths: bool, expr: *Expr) Error!IrTreeAndType {
        return irtreeAndTypeFromExpr(g.c, g.a, g.parent, rule, disallow_autohooks, disallow_chained_fastpaths, expr);
    }

    /// A subexpression's tree by the default rule, as most generators ask.
    pub fn subDefault(g: *const Gen, expr: *Expr) Error!IrTreeAndType {
        return g.sub(default_rule, g.disallow_autohooks, true, expr);
    }

    pub fn msg(g: *const Gen, result: *IrTreeAndType, range: core.Range, text: []const u8) Error!void {
        try result.msgs.push(g.a, .malformed_input, range, text);
    }

    /// `bytecode` interpreted now, as the reference does for a dynamic
    /// ternary, a `symbolof` and a virtual table.
    pub fn interpretTree(g: *const Gen, root: *core.IrNode) Error!core.Interpretation {
        const oplist = try lower.fromIrtree(g.c, g.a, root);
        const bytecode = try lower.bytecodeFromOplist(g.a, &oplist);
        return interpret_.interpret(g.c, bytecode);
    }
};

const Task = struct {
    expr: *Expr,
    wildcard_insts: ?[]const maps.AutoHookWildcardInst = null,
    overridden: ?*const IrTreeAndType = null,
};

/// `e_push_irtree_and_type_from_expr`.
pub fn irtreeAndTypeFromExpr(c: *Ctx, a: Allocator, root_parent: ?*const IrTreeAndType, rule: []const Path, disallow_autohooks_in: bool, disallow_chained_fastpaths: bool, root_expr: *Expr) Error!IrTreeAndType {
    // a `raw` call turns the hooks off for the rest of the generation
    var disallow_autohooks = disallow_autohooks_in;
    var inherited_lenses: std.ArrayList(TypeKey) = .empty;
    var result: IrTreeAndType = .{};
    var tasks: std.ArrayList(Task) = .empty;
    try tasks.append(a, .{ .expr = root_expr });

    var ti: usize = 0;
    while (ti < tasks.items.len) : (ti += 1) {
        const t = tasks.items[ti];
        var expr = t.expr;
        const parent = t.overridden orelse root_parent;

        // poisoned, so it is not used again inside itself
        try build.poison(c, expr);

        const wildcard_restore = c.wildcard_insts;
        if (t.wildcard_insts) |w| c.wildcard_insts = w;

        if (expr.kind == .ref) expr = expr.ref;
        var g: Gen = .{
            .c = c,
            .a = a,
            .parent = parent,
            .overridden = t.overridden,
            .rule = rule,
            .disallow_autohooks = disallow_autohooks,
            .disallow_chained_fastpaths = disallow_chained_fastpaths,
            .inherited_lenses = &inherited_lenses,
        };
        try generate(&g, expr, &result);
        disallow_autohooks = g.disallow_autohooks;

        if (!disallow_chained_fastpaths) try chainedLenses(c, expr, &result);
        try applyIrext(c, a, expr, &result);
        if (!disallow_autohooks and result.mode != .null) try resolveVtable(&g, &result);

        // the parent's tree, then its chain, behind this one
        if (parent) |p| if (!p.root.isNil()) {
            const new_chain = try a.create(IrTreeAndType);
            new_chain.* = p.*;
            if (result.prev != null) {
                // the parent first, then copies of this result's chain
                var tail: *IrTreeAndType = new_chain;
                var it = result.prev;
                while (it) |prev| : (it = prev.prev) {
                    const copy = try a.create(IrTreeAndType);
                    copy.* = prev.*;
                    tail.prev = copy;
                    tail = copy;
                }
                tail.prev = null;
            }
            result.prev = new_chain;
        };

        if (t.overridden != null) result.auto_hook = true;
        c.wildcard_insts = wildcard_restore;

        // the first unpoisoned hook of the type, as another task
        if (!disallow_autohooks and result.mode != .null) {
            for (try hooks.matchesFromTypeKey(c, result.type_key)) |m| {
                if (build.isPoisoned(c, m.expr)) continue;
                const over = try a.create(IrTreeAndType);
                over.* = result;
                try tasks.append(a, .{ .expr = m.expr, .wildcard_insts = m.wildcard_insts, .overridden = over });
                break;
            }
        }
    }

    for (tasks.items) |t| build.unpoison(c, t.expr);

    // the lenses inherited, outermost first
    for (inherited_lenses.items) |k| {
        const src = try cache.typeFromKey(c, k);
        result.type_key = try keys.cons(c, .{
            .kind = src.kind,
            .flags = src.flags,
            .name = src.name,
            .count = src.count,
            .args = src.args,
            .irext = src.irext,
            .access = src.access,
            .expand = src.expand,
            .direct_key = result.type_key,
        });
    }
    return result;
}

fn generate(g: *Gen, expr: *Expr, result: *IrTreeAndType) Error!void {
    switch (expr.kind) {
        .member_access, .array_index => try gen_access.memberOrIndex(g, expr, result),
        .deref => try gen_ops.deref(g, expr, result),
        .address => try gen_ops.address(g, expr, result),
        .cast => try gen_ops.cast(g, expr, result),
        .sizeof => try gen_ops.sizeof(g, expr, result),
        .typeof => try gen_ops.typeof(g, expr, result),
        .symbolof => try gen_ops.symbolof(g, expr, result),
        .byte_swap => try gen_ops.byteSwap(g, expr, result),
        .pos => result.* = try g.sub(default_rule, g.disallow_autohooks, true, expr.first),
        .neg, .bit_not, .log_not => try gen_ops.unary(g, expr, result),
        .mul, .div, .mod, .add, .sub, .lshift, .rshift, .less, .ls_eq, .grtr, .gr_eq, .eq_eq, .nt_eq, .bit_and, .bit_xor, .bit_or, .log_and, .log_or => try gen_ops.binary(g, expr, result),
        .ternary => try gen_ops.ternary(g, expr, result),
        .call => try gen_call.call(g, expr, result),
        .leaf_identifier => try gen_ident.identifier(g, expr, result),
        else => try gen_leaf.leaf(g, expr, result),
    }
}

const shorthand_lenses = [_]struct { []const u8, []const u8 }{
    .{ "x", "hex" },
    .{ "b", "bin" },
    .{ "o", "oct" },
    .{ "d", "dec" },
};

/// The expressions chained after `expr` (`x, hex`): a radix shorthand
/// wraps the type in that lens; anything else after a pointer or array
/// is its element count, through the `array` lens.
fn chainedLenses(c: *Ctx, expr: *Expr, result: *IrTreeAndType) Error!void {
    var chained = expr.next;
    while (!chained.isNil()) : (chained = chained.next) {
        var matched = false;
        if (chained.kind == .leaf_identifier) {
            for (shorthand_lenses) |pair| {
                if (!std.mem.eql(u8, chained.string, pair[0])) continue;
                const spec = macroLookup(c, pair[1]);
                const spec_type = try cache.typeFromKey(c, spec.type_key);
                result.type_key = try keys.cons(c, .{ .kind = .lens, .direct_key = result.type_key, .name = pair[1], .flags = spec_type.flags });
                matched = true;
                break;
            }
        }
        if (matched) continue;
        const kind = keys.kindFromKey(try ops.unwrap(c, result.type_key, Unwrap.all_decorative));
        if (kinds.isPointerOrRef(kind) or kind == .array) {
            const spec = macroLookup(c, "array");
            const spec_type = try cache.typeFromKey(c, spec.type_key);
            const args = try c.arena().alloc(*Expr, 1);
            args[0] = chained;
            result.type_key = try keys.cons(c, .{
                .kind = .lens,
                .flags = spec_type.flags,
                .count = 1,
                .args = args,
                .direct_key = result.type_key,
                .name = spec_type.name,
                .irext = spec_type.irext,
                .access = spec_type.access,
                .expand = spec_type.expand,
            });
        }
    }
}

fn macroLookup(c: *Ctx, name: []const u8) *Expr {
    const m = c.ir.macro_map orelse return core.expr_nil;
    return m.lookup(name);
}

/// The IR extension of the type, or of the first lens, set or meta type
/// over it that has one.
fn applyIrext(c: *Ctx, a: Allocator, expr: *Expr, result: *IrTreeAndType) Error!void {
    const ty = try cache.typeFromKey(c, result.type_key);
    var irext = ty.irext;
    var t = ty;
    var steps: usize = 0;
    while ((t.kind == .lens or t.kind == .set or t.kind.isMeta()) and steps < 256) : (steps += 1) {
        if (t.irext) |f| {
            irext = f;
            break;
        }
        t = try cache.typeFromKey(c, t.direct_type_key);
    }
    if (irext) |f| if (result.user_data == null) {
        const ext = try f(c, a, expr, result);
        result.user_data = ext.user_data;
    };
}

/// A pointer to a class with virtual methods: the type of the object it
/// points at, from the global its virtual table pointer names.
fn resolveVtable(g: *const Gen, result: *IrTreeAndType) Error!void {
    const c = g.c;
    const type_key = try ops.unwrap(c, result.type_key, Unwrap.modifiers);
    if (!kinds.isPointerOrRef(keys.kindFromKey(type_key))) return;
    const ptee_key = try ops.unwrap(c, result.type_key, Unwrap.all);
    const ptee_kind = keys.kindFromKey(ptee_key);
    if (ptee_kind != .@"struct" and ptee_kind != .class) return;
    const ptee = try cache.typeFromKey(c, ptee_key);
    const members = ptee.members orelse return;
    var has_vtable = false;
    for (members[0..@min(members.len, ptee.count)]) |m| {
        if (m.kind == .virtual_method) {
            has_vtable = true;
            break;
        }
    }
    if (!has_vtable) return;

    const base_tree = try build.resolveToValue(c, g.a, result.mode, result.root, result.type_key);
    const interp = try g.interpretTree(base_tree);
    const class_base = interp.value.int;
    const addr_size: usize = @intCast(@min(8, keys.byteSizeFromKey(c, type_key)));
    var vtable_bytes: [8]u8 = @splat(0);
    if (!c.spaceRead(interp.space, vtable_bytes[0..addr_size], null, .{ .min = class_base, .max = class_base +% addr_size })) return;
    const vtable_vaddr = std.mem.readInt(u64, &vtable_bytes, .little);
    for (c.base.modules) |*m| {
        if (!(m.vaddr_range.min <= vtable_vaddr and vtable_vaddr < m.vaddr_range.max)) continue;
        const rdi = c.dbgInfoFromModule(m).rdi;
        const global = rdi.globalVariableFromVoff(vtable_vaddr - m.vaddr_range.min);
        if (global.container_flags & rdi_format.ContainerFlags.kind_mask == rdi_format.ContainerKind.type_kind) {
            const udt = rdi.element(.udts, global.container_idx);
            const node = rdi.element(.type_nodes, udt.self_type_idx);
            const derived = keys.ext(keys.kindFromRdi(node.kind), udt.self_type_idx, m.dbg_info_num);
            result.type_key = try keys.consPtr(c, m.arch, derived, 1, 0);
        }
        break;
    }
}
