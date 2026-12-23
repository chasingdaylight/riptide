//! Tests: an attachment's name, URI and block, the list kept without
//! repeats, and the prompt as the transcript shows it.

const std = @import("std");
const attachments = @import("../attachments.zig");

const testing = std.testing;

test "ide agents acp attachments: names, URIs with the lines, blocks and the shown prompt" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var list: attachments.List = .init(testing.allocator);
    defer list.deinit();
    try list.add("C:\\work\\my proj\\src\\main.zig", .{ 3, 5 });
    try list.add("C:\\work\\my proj\\src\\main.zig", .{ 3, 5 });
    try list.add("c:\\WORK\\my proj\\src\\main.zig", .{ 3, 5 });
    try list.add("C:\\work\\my proj\\a.c", .{ 4, 4 });
    try list.add("C:\\work\\my proj\\a.c", null);
    const items = list.items.items;
    try testing.expectEqual(3, items.len);
    try testing.expectEqualStrings("main.zig (3:5)", try attachments.name(a, items[0]));
    try testing.expectEqualStrings("a.c (4)", try attachments.name(a, items[1]));
    try testing.expectEqualStrings("a.c", try attachments.name(a, items[2]));
    try testing.expectEqualStrings("file:///C:/work/my%20proj/src/main.zig#L3:5", try attachments.uri(a, items[0]));
    try testing.expectEqualStrings("file:///C:/work/my%20proj/a.c#L4:4", try attachments.uri(a, items[1]));
    try testing.expectEqualStrings("file:///C:/work/my%20proj/a.c", try attachments.uri(a, items[2]));

    const b = try attachments.blocks(a, "fix this", items[0..2]);
    try testing.expectEqual(3, b.len);
    try testing.expectEqualStrings("fix this", b[0].text);
    try testing.expectEqualStrings("main.zig (3:5)", b[1].resource_link.name);
    const alone = try attachments.blocks(a, "", items[0..1]);
    try testing.expectEqual(1, alone.len);
    try testing.expect(alone[0] == .resource_link);

    try testing.expectEqualStrings("fix this\n@main.zig (3:5)\n@a.c (4)", try attachments.shown(a, "fix this", items[0..2]));
    try testing.expectEqualStrings("@a.c", try attachments.shown(a, "", items[2..3]));

    list.remove(0);
    try testing.expectEqual(2, list.items.items.len);
    list.clear();
    try testing.expectEqual(0, list.items.items.len);
}
