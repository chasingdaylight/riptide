const std = @import("std");
const text = @import("rstd").text;
const find = @import("../find.zig");

const testing = std.testing;
const Buffer = text.Buffer;

fn expectText(buf: *const Buffer, want: []const u8) !void {
    const got = try buf.slice(testing.allocator, .{ .min = 0, .max = buf.len() });
    defer testing.allocator.free(got);
    try testing.expectEqualStrings(want, got);
}

fn expectSelected(buf: *const Buffer, min: u64, max: u64) !void {
    const s = buf.primarySelection();
    try testing.expectEqual(min, s.mark);
    try testing.expectEqual(max, s.cursor);
}

test "editor find: next and previous go round the ends" {
    var buf: Buffer = try .initText(testing.allocator, "one Two two\nTWO\n");
    defer buf.deinit();
    try testing.expect(try find.next(testing.allocator, &buf, "two", false));
    try expectSelected(&buf, 4, 7);
    try testing.expect(try find.next(testing.allocator, &buf, "two", false));
    try expectSelected(&buf, 8, 11);
    try testing.expect(try find.next(testing.allocator, &buf, "two", false));
    try expectSelected(&buf, 12, 15);
    try testing.expect(try find.next(testing.allocator, &buf, "two", false));
    try expectSelected(&buf, 4, 7);
    try testing.expect(try find.next(testing.allocator, &buf, "two", true));
    try expectSelected(&buf, 12, 15);
    try testing.expect(!try find.next(testing.allocator, &buf, "three", false));
    try testing.expect(!try find.next(testing.allocator, &buf, "", false));
}

test "editor find: replacing the match selected, then all, each undone" {
    var buf: Buffer = try .initText(testing.allocator, "a cat, a Cat, a dog");
    defer buf.deinit();
    // a selection that holds no match only moves
    try testing.expect(try find.replaceNext(testing.allocator, &buf, "cat", "bird"));
    try expectText(&buf, "a cat, a Cat, a dog");
    try expectSelected(&buf, 2, 5);
    try testing.expect(try find.replaceNext(testing.allocator, &buf, "cat", "bird"));
    try expectText(&buf, "a bird, a Cat, a dog");
    try expectSelected(&buf, 10, 13);
    try testing.expect(try buf.undo());
    try expectText(&buf, "a cat, a Cat, a dog");
    try testing.expectEqual(@as(usize, 2), try find.replaceAll(testing.allocator, &buf, "cat", "ox"));
    try expectText(&buf, "a ox, a ox, a dog");
    try testing.expectEqual(@as(usize, 0), try find.replaceAll(testing.allocator, &buf, "cat", "ox"));
    try testing.expect(try buf.undo());
    try expectText(&buf, "a cat, a Cat, a dog");
}
