const std = @import("std");
const Index = @import("../Index.zig");

const testing = std.testing;
const io = testing.io;

const zls = @embedFile("manifests/zls.riptide_package");
const theme = @embedFile("manifests/theme.riptide_package");

/// `zls`'s manifest at another version.
fn zlsAt(arena: std.mem.Allocator, version: []const u8, riptide: []const u8) ![]const u8 {
    const a = try std.mem.replaceOwned(u8, arena, zls, "version: \"0.17.1\"", try arena.print("version: \"{s}\"", .{version}));
    return std.mem.replaceOwned(u8, arena, a, "riptide: \"0.1.0\"", try arena.print("riptide: \"{s}\"", .{riptide}));
}

test "an index's folder" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const files = [_]struct { []const u8, []const u8 }{
        .{ "zls/0.17.1.riptide_package", zls },
        .{ "zls/0.16.0.riptide_package", try zlsAt(a, "0.16.0", "0.1.0") },
        .{ "zls/0.18.0.riptide_package", try zlsAt(a, "0.18.0", "9.0.0") },
        .{ "zls/readme.md", "not a manifest" },
        .{ "dusk/1.0.0.riptide_package", theme },
        // named for another version, and in another package's folder
        .{ "dusk/1.0.1.riptide_package", theme },
        .{ "night/1.0.0.riptide_package", theme },
        .{ "broken/1.0.0.riptide_package", "package: { name: \"broken\"" },
    };
    for (files) |f| {
        if (std.Io.Dir.path.dirname(f[0])) |d| try tmp.dir.createDirPath(io, d);
        try tmp.dir.writeFile(io, .{ .sub_path = f[0], .data = f[1] });
    }
    const index = try Index.readDir(a, io, tmp.dir);
    try testing.expectEqual(7, index.entries.len);
    const paths = [_][]const u8{
        "broken/1.0.0.riptide_package",
        "dusk/1.0.0.riptide_package",
        "dusk/1.0.1.riptide_package",
        "night/1.0.0.riptide_package",
        "zls/0.16.0.riptide_package",
        "zls/0.17.1.riptide_package",
        "zls/0.18.0.riptide_package",
    };
    const ok = [_]bool{ false, true, false, false, true, true, true };
    for (index.entries, paths, ok) |e, p, o| {
        try testing.expectEqualStrings(p, e.path);
        try testing.expectEqual(o, e.result == .ok);
    }
    try testing.expect(std.mem.find(u8, index.entries[2].result.bad.message, "not named for its version") != null);
    try testing.expect(std.mem.find(u8, index.entries[3].result.bad.message, "not named for the package") != null);

    // 0.18.0 wants a newer RIPTIDE
    const v: std.SemanticVersion = .{ .major = 0, .minor = 1, .patch = 0 };
    const best = index.newest("zls", "x86_64-windows", v) orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("0.17.1", best.version_text);
    const later = index.newest("zls", "x86_64-windows", .{ .major = 9, .minor = 0, .patch = 0 }) orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("0.18.0", later.version_text);
    try testing.expect(index.newest("zls", "x86_64-linux", v) == null);
    try testing.expect(index.newest("none", "x86_64-windows", v) == null);

    const names = try index.names(a);
    try testing.expectEqual(2, names.len);
    try testing.expectEqualStrings("dusk", names[0]);
    try testing.expectEqualStrings("zls", names[1]);
}
