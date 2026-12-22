//! The engine's path helpers.

const std = @import("std");
const paths = @import("../paths.zig");

const testing = std.testing;

test "engine paths: relative to a folder, as the reference makes them" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    try testing.expectEqualStrings("src/main.c", try paths.relativeFrom(a, "c:/work/app/src/main.c", "c:/work/app"));
    try testing.expectEqualStrings("../lib/x.c", try paths.relativeFrom(a, "C:/work/lib/x.c", "c:/work/app"));
    try testing.expectEqualStrings("d:/other/y.c", try paths.relativeFrom(a, "d:/other/y.c", "c:/work/app"));
    try testing.expectEqualStrings("c:/work/app/z.c", try paths.relativeFrom(a, "c:/work/app/z.c", ""));
}

test "engine paths: normal forms" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    try testing.expectEqualStrings("C:/a/c/d.exe", try paths.normalized(a, "C:\\a\\b\\..\\c\\.\\d.exe"));
    try testing.expectEqualStrings("c:/a/b.c", try paths.lowerSlashes(a, "C:\\A\\b.C"));
    try testing.expectEqualStrings("C:/a/b", paths.chopLastDot("C:/a/b.exe"));
    try testing.expectEqualStrings("b.exe", paths.fileName("C:/a/b.exe"));
    try testing.expectEqualStrings("C:/a", paths.folder("C:/a/b.exe"));
}
