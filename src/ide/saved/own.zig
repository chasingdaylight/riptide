//! A copy of plain data with all it points to, for a written form's parts
//! that the new state keeps in an arena of its own (#787).

const std = @import("std");

const Allocator = std.mem.Allocator;

/// `value` with its slices and strings, and those within them, in `arena`.
pub fn own(arena: Allocator, value: anytype) Allocator.Error!@TypeOf(value) {
    const T = @TypeOf(value);
    switch (@typeInfo(T)) {
        .pointer => |p| {
            comptime std.debug.assert(p.size == .slice);
            if (p.child == u8) return arena.dupe(u8, value);
            const out = try arena.alloc(p.child, value.len);
            for (out, value) |*to, v| to.* = try own(arena, v);
            return out;
        },
        .optional => return if (value) |v| try own(arena, v) else null,
        .@"struct" => |s| {
            var out = value;
            inline for (s.field_names) |name| @field(out, name) = try own(arena, @field(value, name));
            return out;
        },
        .@"union" => return switch (value) {
            inline else => |v, tag| @unionInit(T, @tagName(tag), try own(arena, v)),
        },
        else => return value,
    }
}
