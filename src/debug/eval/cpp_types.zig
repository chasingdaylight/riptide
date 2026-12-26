//! How the types of MSVC's C++ library show (#863), by the reference's
//! views (`lenses.stl_type_views`). Another library's types have the same
//! names, so a view is a type's only where it has the member the view
//! reads; those of LLVM's and GCC's have views of their own (#875).

const std = @import("std");
const core = @import("core.zig");
const lenses = @import("lenses.zig");
const cache = @import("types/cache.zig");
const ops = @import("types/ops.zig");
const libcxx_types = @import("libcxx_types.zig");
const gnu_cxx_types = @import("gnu_cxx_types.zig");
const zig_types = @import("zig_types.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("Ctx.zig");

/// The hook of a type of Zig's, or of one of the C++ libraries.
pub fn hookFromType(c: *Ctx, a: Allocator, named: core.TypeKey) core.Error!?[]const u8 {
    // DWARF says `std::string` where a PDB has the structure
    const key = try ops.unwrap(c, named, ops.Unwrap.aliases | ops.Unwrap.modifiers);
    if (try zig_types.hookFromType(c, a, key)) |e| return e;
    if (try libcxx_types.hookFromType(c, a, key)) |e| return e;
    if (try gnu_cxx_types.hookFromType(c, a, key)) |e| return e;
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
