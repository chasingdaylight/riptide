//! A hunk of a diff as a patch of its own (#384).

const std = @import("std");
const git = @import("../git/__root__.zig");

const testing = std.testing;

test "git hunk: the header and one hunk, carriage returns kept" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "diff --git a/a.c b/a.c\nindex 1..2 100644\n--- a/a.c\n+++ b/a.c\n";
    const first = "@@ -1,2 +1,2 @@\n-one\r\n+uno\r\n two\r\n";
    const second = "@@ -9 +9 @@ f\n-nine\n+ninth\n\\ No newline at end of file\n";
    const lines = try git.diff.parse(a, head ++ first ++ second);
    try testing.expectEqual(@as(?usize, null), git.hunk.of(lines, 2));
    try testing.expectEqual(@as(?usize, 4), git.hunk.of(lines, 6));
    try testing.expectEqual(@as(?usize, 8), git.hunk.of(lines, 10));
    try testing.expectEqualStrings(head ++ first, try git.hunk.patch(a, lines, 4));
    try testing.expectEqualStrings(head ++ second, try git.hunk.patch(a, lines, 8));
}
