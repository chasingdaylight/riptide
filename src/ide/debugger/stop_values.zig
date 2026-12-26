//! What a stop leaves besides the program's own variables: `$exception`, the
//! object a C++ exception threw, as a name for expressions and the first row
//! of Locals (#874). Not the reference's.

const std = @import("std");
const eval = @import("../../debug/eval/__root__.zig");
const engine = @import("../../debug/engine/__root__.zig");

const core = eval.core;
const Allocator = std.mem.Allocator;

pub const exception_name = "$exception";

/// `$exception` as a macro of `macro_map`, where the program's debug
/// information has the type thrown. The names it now has, in `a`.
pub fn insert(c: *eval.Ctx, a: Allocator, macro_map: *eval.maps.ExprMap, thrown: engine.Thrown) core.Error![]const []const u8 {
    const object = thrown.object orelse return &.{};
    for (try typesOf(a, thrown.type_name)) |t| {
        const text = try a.print("*({s} *)0x{x}", .{ t, object });
        const e = try eval.bundles.evalFromString(c, text);
        if (e.msgs.max_kind != .null or e.irtree.mode == .null) continue;
        const parsed = try eval.bundles.parseFromString(c, text);
        try macro_map.insert(a, exception_name, parsed.expr);
        return a.dupe([]const u8, &.{exception_name});
    }
    return &.{};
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
