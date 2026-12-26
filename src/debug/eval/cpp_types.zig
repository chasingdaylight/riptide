//! How the types of MSVC's C++ library show (#863), by the reference's
//! views (`lenses.stl_type_views`). Another library's types have the same
//! names, so a view is a type's only where it has the member the view
//! reads; GCC's `std::vector` stays as it is.

const std = @import("std");
const core = @import("core.zig");
const lenses = @import("lenses.zig");
const cache = @import("types/cache.zig");
const zig_types = @import("zig_types.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("Ctx.zig");

/// The hook of a type of Zig's, else of MSVC's library.
pub fn hookFromType(c: *Ctx, a: Allocator, key: core.TypeKey) core.Error!?[]const u8 {
    if (try zig_types.hookFromType(c, a, key)) |e| return e;
    const t = try cache.typeFromKey(c, key);
    if (t.kind != .@"struct" and t.kind != .class) return null;
    for (lenses.stl_type_views) |v| {
        // `std::vector<?>`, to its `<`
        const name = v.pattern[0 .. v.pattern.len - "?>".len];
        if (!std.mem.startsWith(u8, t.name, name)) continue;
        for (try cache.dataMembers(c, key)) |m| {
            if (std.mem.eql(u8, m.name, "_Mypair") or std.mem.eql(u8, m.name, "_Mydata")) return v.expr;
        }
    }
    return null;
}
