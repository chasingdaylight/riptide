//! What a stop leaves besides the program's own variables: `$exception`, the
//! object a C++ exception threw (#874), and `$returned`, what the function
//! that was stepped out of returned (#866), as names for expressions and the
//! first rows of Locals. Not the reference's.

const std = @import("std");
const eval = @import("../../debug/eval/__root__.zig");
const engine = @import("../../debug/engine/__root__.zig");
const Evaluator = @import("Evaluator.zig");

const core = eval.core;
const Allocator = std.mem.Allocator;

pub const exception_name = "$exception";
pub const returned_name = "$returned";

/// The names of what the stop of `in` left, in `a`, each a macro of
/// `macro_map`.
pub fn insert(c: *eval.Ctx, a: Allocator, macro_map: *eval.maps.ExprMap, in: Evaluator.Input) core.Error![]const []const u8 {
    var names: std.ArrayList([]const u8) = .empty;
    if (try exceptionExpr(c, a, in.thrown)) |e| {
        try macro_map.insert(a, exception_name, e);
        try names.append(a, exception_name);
    }
    if (in.returned) |r| if (try returnedExpr(c, a, r, in)) |e| {
        try macro_map.insert(a, returned_name, e);
        try names.append(a, returned_name);
    };
    return names.items;
}

fn returnedExpr(c: *eval.Ctx, a: Allocator, r: engine.returned.Returned, in: Evaluator.Input) core.Error!?*core.Expr {
    const module = for (c.base.modules) |*m| {
        if (m.vaddr_range.min == r.module_base) break m;
    } else return null;
    const node = c.dbgInfoFromModule(module).rdi.element(.type_nodes, r.type_idx);
    if (node.kind == .null) return null;
    var oplist: core.OpList = .{};
    try eval.ir.build.pushUconst(a, &oplist, switch (r.place) {
        inline else => |v| v,
    });
    const e = try eval.expr.push(a, .leaf_bytecode, .{});
    e.bytecode = try eval.ir.lower.bytecodeFromOplist(a, &oplist);
    e.type_key = eval.types.keys.ext(eval.types.keys.kindFromRdi(node.kind), r.type_idx, module.dbg_info_num);
    e.mode = if (r.place == .value) .value else .offset;
    e.space = switch (r.place) {
        .register => Evaluator.spaceOf(Evaluator.space_kind.registers, in.thread),
        .memory, .value => module.space,
    };
    return e;
}

/// The object thrown, where the program's debug information has its type.
fn exceptionExpr(c: *eval.Ctx, a: Allocator, thrown: engine.Thrown) core.Error!?*core.Expr {
    const object = thrown.object orelse return null;
    for (try typesOf(a, thrown.type_name)) |t| {
        const text = try a.print("*({s} *)0x{x}", .{ t, object });
        const e = try eval.bundles.evalFromString(c, text);
        if (e.msgs.max_kind != .null or e.irtree.mode == .null) continue;
        return (try eval.bundles.parseFromString(c, text)).expr;
    }
    return null;
}

/// A type's name as an expression may have it: quoted, since it can have
/// any character, and as a PDB spaces it.
fn typesOf(a: Allocator, name: []const u8) Allocator.Error![]const []const u8 {
    if (name.len == 0 or std.mem.findScalar(u8, name, '`') != null) return &.{};
    if (std.mem.endsWith(u8, name, "*")) {
        const plain = try std.mem.replaceOwned(u8, a, name, "const", "");
        return a.dupe([]const u8, &.{std.mem.trim(u8, plain, " ")});
    }
    return a.dupe([]const u8, &.{
        try a.print("`{s}`", .{name}),
        try a.print("`{s}`", .{try std.mem.replaceOwned(u8, a, name, ", ", ",")}),
    });
}
