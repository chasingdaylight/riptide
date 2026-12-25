//! How Zig's types show (#257), as Zig 0.17.1's LLVM back end records them
//! in a PDB: a slice is a struct `[]T` of `ptr` and `len`; an optional
//! `?T` (not of a pointer) a struct of `payload` and `some`; an error
//! union `E!T` a struct of `error` (an `anyerror` enum, 0 named `null`)
//! and `payload`; a tagged union (and, in a safe build, a bare one) a
//! struct of `payload`, a union named `X:Payload`, and `tag`, an enum.
//! Slices and error unions are type views by name; optionals and tagged
//! unions are known by their members, since a pattern's `?` cannot be
//! matched as such and a union's name says nothing, so they are hooks
//! made for each type met (`AutoHookMap.fallback`). Not the reference's.

const std = @import("std");
const core = @import("core.zig");
const lenses = @import("lenses.zig");
const cache = @import("types/cache.zig");
const ops = @import("types/ops.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("Ctx.zig");
const Unwrap = ops.Unwrap;

/// The type views of slices and error unions.
pub const type_views = [_]lenses.TypeView{
    .{ .pattern = "[]?", .expr = "array(ptr, len)" },
    .{ .pattern = "[:?]?", .expr = "array(ptr, len)" },
    .{ .pattern = "?!?", .expr = "$.error ? $.error : $.payload" },
};

/// What a null optional shows.
const null_expr = "\"null\"";

/// The hook expression of an optional or a tagged union of `key`, or null
/// for any other type.
pub fn hookFromType(c: *Ctx, a: Allocator, key: core.TypeKey) core.Error!?[]const u8 {
    const t = try cache.typeFromKey(c, key);
    if (t.kind != .@"struct") return null;
    const members = try cache.dataMembers(c, key);
    if (members.len != 2) return null;
    const payload = memberNamed(members, "payload") orelse return null;
    if (t.name.len > 1 and t.name[0] == '?') {
        if (memberNamed(members, "some") == null) return null;
        return try a.print("$.some ? $.payload : {s}", .{null_expr});
    }
    const tag = memberNamed(members, "tag") orelse return null;
    const union_key = try ops.unwrap(c, payload.type_key, Unwrap.all_decorative);
    const u = try cache.typeFromKey(c, union_key);
    if (u.kind != .@"union" or !std.mem.endsWith(u8, u.name, ":Payload")) return null;
    const tag_key = try ops.unwrap(c, tag.type_key, Unwrap.all_decorative & ~Unwrap.enums);
    if ((try cache.typeFromKey(c, tag_key)).kind != .@"enum") return null;
    return try unionExpr(c, a, union_key, tag_key);
}

fn memberNamed(members: []const core.Member, name: []const u8) ?core.Member {
    for (members) |m| if (std.mem.eql(u8, m.name, name)) return m;
    return null;
}

/// The active field's value, chosen by the tag's value; a field of no size
/// shows its name as Zig writes its literal (`.none`), and a value no
/// field has shows the tag. A lens on a side would be lost where the
/// sides' types match, so the field's name is not shown with its value.
fn unionExpr(c: *Ctx, a: Allocator, union_key: core.TypeKey, tag_key: core.TypeKey) core.Error![]const u8 {
    var out: std.Io.Writer.Allocating = .init(a);
    const w = &out.writer;
    var open: usize = 0;
    for (try cache.enumVals(c, tag_key)) |v| {
        const field = try cache.memberFromName(c, union_key, v.name);
        if (field.kind == .null) continue;
        if ((try cache.typeFromKey(c, field.type_key)).byte_size == 0) {
            w.print("$.tag == {d} ? \".{s}\" : (", .{ v.val, v.name }) catch return error.OutOfMemory;
        } else {
            w.print("$.tag == {d} ? $.payload.{s} : (", .{ v.val, v.name }) catch return error.OutOfMemory;
        }
        open += 1;
    }
    w.writeAll("$.tag") catch return error.OutOfMemory;
    w.splatByteAll(')', open) catch return error.OutOfMemory;
    return out.written();
}
