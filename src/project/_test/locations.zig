//! Tests: the places in files a line of a tool's output names.

const std = @import("std");
const locations = @import("../locations.zig");

const testing = std.testing;

fn expectOne(line: []const u8, path: []const u8, l: u32, c: u32) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const found = try locations.find(arena.allocator(), line);
    try testing.expectEqual(@as(usize, 1), found.len);
    try testing.expectEqualStrings(path, found[0].path);
    try testing.expectEqual(l, found[0].line);
    try testing.expectEqual(c, found[0].column);
    try testing.expectEqualStrings(path, line[found[0].min .. found[0].min + path.len]);
}

test "locations: messages, stack frames and MSVC's form" {
    try expectOne("src/main.zig:3:5: error: use of undeclared identifier 'x'", "src/main.zig", 3, 5);
    try expectOne("C:\\p\\src\\main.zig:12:1: 0x7ff6 in main (hello.exe)", "C:\\p\\src\\main.zig", 12, 1);
    try expectOne("    in a.c:40 somewhere", "a.c", 40, 1);
    try expectOne("D:\\w\\b.c(9,3): error: msvc style", "D:\\w\\b.c", 9, 3);
    try expectOne("see (lib/x.h(7)) here", "lib/x.h", 7, 1);
    // a path with spaces where it begins a compiler's message
    try expectOne("C:\\My Files\\a.zig:2:4: note: here", "C:\\My Files\\a.zig", 2, 4);
}

test "locations: what is not a place" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "at 12:30:45 it ended", "http://host.org:8080/x", "error: nothing here", "C:", "x.zig:3abc", "ratio 1.5:3" }) |line| {
        try testing.expectEqual(@as(usize, 0), (try locations.find(a, line)).len);
    }
    // two on a line, and the one at a byte
    const line = "a.zig:1:2 and b/c.zig:3";
    try testing.expectEqual(@as(usize, 2), (try locations.find(a, line)).len);
    const second = (try locations.at(a, line, 15)) orelse return error.TestExpectedLocation;
    try testing.expectEqualStrings("b/c.zig", second.path);
    try testing.expect(try locations.at(a, line, 10) == null);
}
