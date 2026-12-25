//! The text of a written form (#786; `docs/design.md`, "The written form
//! of the state"): ZON of a plain struct made for it. A field the text does
//! not have is at its default, and one the struct does not have is passed
//! over, as the two may be of different builds.

const std = @import("std");

const Allocator = std.mem.Allocator;

/// `value` as text, in `arena`; fields at their defaults are left out.
pub fn write(arena: Allocator, value: anytype) Allocator.Error![:0]u8 {
    var out: std.Io.Writer.Allocating = .init(arena);
    std.zon.stringify.serializeArbitraryDepth(value, .{ .whitespace = false, .emit_default_optional_fields = false }, &out.writer) catch return error.OutOfMemory;
    return out.toOwnedSliceSentinel(0);
}

/// The `T` that `source` is the text of, in `arena`.
pub fn read(comptime T: type, arena: Allocator, source: [:0]const u8) error{ OutOfMemory, Unreadable }!T {
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    return std.zon.parse.fromSlice(T, .{
        .gpa = arena,
        .arena = arena,
        .source = source,
        .diagnostics = &diagnostics,
        .ignore_unknown_fields = true,
    }) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.ParseZon => error.Unreadable,
    };
}
