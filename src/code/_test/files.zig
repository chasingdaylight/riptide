//! Tests: the names of a form's files.

const std = @import("std");
const files = @import("../files.zig");

const testing = std.testing;

test "a form's file names are the arena's own" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    for ([_][]const u8{ "in/a.form.zig", "in/a.form.c" }) |path| {
        var given: [16]u8 = undefined;
        const p = given[0..path.len];
        @memcpy(p, path);
        const where = try files.paths(arena_state.allocator(), p);
        @memset(p, 'x');
        try testing.expectEqualStrings(path, where.paths[0]);
        try testing.expectEqualStrings("a", where.stem);
    }
}
