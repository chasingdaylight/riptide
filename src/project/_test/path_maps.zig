const std = @import("std");
const path_maps = @import("../path_maps.zig");
const Settings = @import("../Settings.zig");

const testing = std.testing;

test "project: file path maps, both ways, by whole folder names" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const maps = [_]path_maps.PathMap{ .{ .source = "D:/ci/work/", .dest = "C:\\me\\app" }, .{ .source = "/home/ci/lib", .dest = "C:/me/lib" } };
    try testing.expectEqualStrings("C:\\me\\app\\src\\main.c", try path_maps.local(a, &maps, "d:\\CI\\work\\src\\main.c"));
    try testing.expectEqualStrings("C:/me/lib/main.c", try path_maps.local(a, &maps, "/home/ci/lib/main.c"));
    // the same name in a folder that begins alike
    try testing.expectEqualStrings("D:/ci/workshop/main.c", try path_maps.local(a, &maps, "D:/ci/workshop/main.c"));
    const back = try path_maps.sources(a, &maps, "c:/me/app/src/main.c");
    try testing.expectEqual(2, back.len);
    try testing.expectEqualStrings("c:/me/app/src/main.c", back[0]);
    try testing.expectEqualStrings("D:/ci/work/src/main.c", back[1]);
    try testing.expectEqual(1, (try path_maps.sources(a, &maps, "C:/me/other/main.c")).len);
}

test "project: the file path map between two places of a file" {
    const cases = [_][4][]const u8{
        .{ "C:/1/2/foo/bar.c", "C:/2/3/foo/bar.c", "C:/1/2", "C:/2/3" },
        .{ "D:\\ci\\App\\a.c", "C:/me/app/a.c", "D:\\ci", "C:/me" },
        .{ "/home/ci/app/src/a.c", "C:/app/src/a.c", "/home/ci", "C:" },
        // another drive, and nothing alike
        .{ "D:/app/a.c", "C:/app/a.c", "D:", "C:" },
        .{ "C:/foo/bar.c", "D:/1/2.c", "C:/foo/bar.c", "D:/1/2.c" },
    };
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for (cases) |c| {
        const m = path_maps.between(c[0], c[1]);
        try testing.expectEqualStrings(c[2], m.source);
        try testing.expectEqualStrings(c[3], m.dest);
        const there = try path_maps.local(arena.allocator(), &.{m}, c[0]);
        try testing.expect(path_maps.sameFolder(c[1], there) or c[1].len == there.len);
    }
}

test "project: file path maps in the project file" {
    var s: Settings = try .read(testing.allocator, "file_path_map: { source: \"D:/ci\", dest: \"C:/me\" }\n");
    defer s.deinit();
    const out = try s.write(testing.allocator);
    defer testing.allocator.free(out);
    var again: Settings = try .read(testing.allocator, out);
    defer again.deinit();
    const maps = again.debugging.path_maps.items;
    try testing.expectEqual(1, maps.len);
    try testing.expectEqualStrings("D:/ci", maps[0].source);
    try testing.expectEqualStrings("C:/me", maps[0].dest);
}
