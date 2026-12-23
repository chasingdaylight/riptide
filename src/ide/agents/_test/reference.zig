//! Tests: the reference typed for an agent, its lines from a selection, and
//! its path from the project's folder.

const std = @import("std");
const rstd = @import("rstd");
const reference = @import("../reference.zig");

const testing = std.testing;
const Buffer = rstd.text.Buffer;

test "ide agent reference: each agent's form, one line and none" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expectEqualStrings("@src/main.zig#3-7", try reference.text(arena, .opencode, "src/main.zig", .{ 3, 7 }));
    try testing.expectEqualStrings("@src/main.zig#L3-7", try reference.text(arena, .claude, "src/main.zig", .{ 3, 7 }));
    try testing.expectEqualStrings("@a.c#L4", try reference.text(arena, .claude, "a.c", .{ 4, 4 }));
    try testing.expectEqualStrings("@a.c#4", try reference.text(arena, .opencode, "a.c", .{ 4, 4 }));
    try testing.expectEqualStrings("@a.c", try reference.text(arena, .claude, "a.c", null));
}

test "ide agent reference: the lines of a selection, the line it ends at the start of left out" {
    var buf: Buffer = try .initText(testing.allocator, "one\ntwo\nthree\nfour\n");
    defer buf.deinit();
    try testing.expect(reference.linesOf(&buf, .at(5)) == null);
    // "wo\nth"
    try testing.expectEqual([2]u64{ 2, 3 }, reference.linesOf(&buf, .{ .cursor = 5, .mark = 10 }) orelse return error.Missing);
    // backward, the same
    try testing.expectEqual([2]u64{ 2, 3 }, reference.linesOf(&buf, .{ .cursor = 10, .mark = 5 }) orelse return error.Missing);
    // the whole of lines 1 and 2, ending at line 3's start
    try testing.expectEqual([2]u64{ 1, 2 }, reference.linesOf(&buf, .{ .cursor = 0, .mark = 8 }) orelse return error.Missing);
    try testing.expectEqual([2]u64{ 1, 1 }, reference.linesOf(&buf, .{ .cursor = 0, .mark = 2 }) orelse return error.Missing);
}

test "ide agent reference: the path from the project's folder" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expectEqualStrings("src/main.zig", try reference.relative(arena, "C:\\work\\proj", "C:\\work\\proj\\src\\main.zig"));
    try testing.expectEqualStrings("src/main.zig", try reference.relative(arena, "c:\\work\\proj\\", "C:\\work\\proj\\src\\main.zig"));
    try testing.expectEqualStrings("C:/other/x.zig", try reference.relative(arena, "C:\\work\\proj", "C:\\other\\x.zig"));
    try testing.expectEqualStrings("C:/work/project2/x.zig", try reference.relative(arena, "C:\\work\\proj", "C:\\work\\project2\\x.zig"));
    try testing.expectEqualStrings("C:/x.zig", try reference.relative(arena, "", "C:\\x.zig"));
}
