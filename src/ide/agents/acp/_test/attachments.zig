//! Tests: an attachment's name, URI and block, the list kept without
//! repeats, a note first, and the prompt as the transcript shows it.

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

    try list.addNote("C:\\work\\a.c", "Again, less.");
    const noted = try attachments.blocks(a, "go on", list.items.items, .{}, null);
    try testing.expectEqual(5, noted.len);
    try testing.expectEqualStrings("Again, less.", noted[0].text);
    try testing.expectEqualStrings("go on", noted[1].text);
    try testing.expectEqualStrings("the hunks kept of a.c", try attachments.name(a, list.items.items[3]));
    list.dropNotes();
    try testing.expectEqual(3, list.items.items.len);

    const b = try attachments.blocks(a, "fix this", items[0..2], .{}, null);
    try testing.expectEqual(3, b.len);
    try testing.expectEqualStrings("fix this", b[0].text);
    try testing.expectEqualStrings("main.zig (3:5)", b[1].resource_link.name);
    const alone = try attachments.blocks(a, "", items[0..1], .{}, null);
    try testing.expectEqual(1, alone.len);
    try testing.expect(alone[0] == .resource_link);

    try testing.expectEqualStrings("fix this\n@main.zig (3:5)\n@a.c (4)", try attachments.shown(a, "fix this", items[0..2]));
    try testing.expectEqualStrings("@a.c", try attachments.shown(a, "", items[2..3]));

    list.remove(0);
    try testing.expectEqual(2, list.items.items.len);
    list.clear();
    try testing.expectEqual(0, list.items.items.len);
}

fn read(_: *anyopaque, arena: std.mem.Allocator, p: []const u8) std.mem.Allocator.Error!?[]const u8 {
    if (std.mem.endsWith(u8, p, "a.c")) return "one\ntwo\nthree";
    if (std.mem.endsWith(u8, p, "p.PNG")) return "\x89PNG";
    if (std.mem.endsWith(u8, p, "b.bin")) return "a\x00b";
    if (std.mem.endsWith(u8, p, "big.txt")) {
        const big = try arena.alloc(u8, attachments.max_text + 1);
        @memset(big, 'x');
        return big;
    }
    return null;
}

test "ide agents acp attachments: files embedded and images, where the agent takes them" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var list: attachments.List = .init(testing.allocator);
    defer list.deinit();
    try list.add("C:\\p\\a.c", .{ 2, 3 });
    try list.add("C:\\p\\a.c", .{ 1, 1 });
    try list.add("C:\\p\\p.PNG", null);
    try list.add("C:\\p\\b.bin", null);
    try list.add("C:\\p\\big.txt", null);
    try list.add("C:\\p\\gone.txt", null);
    try list.addImage(try testing.allocator.dupe(u8, "\x89PNG 1"));
    try testing.expect(list.hasImage());
    var none: u8 = 0;
    const reader: attachments.Reader = .{ .ctx = &none, .func = read };
    const b = try attachments.blocks(a, "", list.items.items, .{ .image = true, .embedded = true }, reader);
    try testing.expectEqual(7, b.len);
    try testing.expectEqualStrings("two\nthree", b[0].resource.text);
    try testing.expectEqualStrings("file:///C:/p/a.c#L2:3", b[0].resource.uri);
    try testing.expectEqualStrings("one\n", b[1].resource.text);
    try testing.expectEqualStrings("image/png", b[2].image.mime);
    // binary, too large and gone: links
    for (b[3..6]) |x| try testing.expect(x == .resource_link);
    try testing.expectEqualStrings("\x89PNG 1", b[6].image.data);
    try testing.expectEqualStrings("image 1", try attachments.name(a, list.items.items[6]));
    // an agent that takes neither gets links, and no image of the clipboard's
    const plain = try attachments.blocks(a, "", list.items.items, .{}, reader);
    try testing.expectEqual(6, plain.len);
    for (plain) |x| try testing.expect(x == .resource_link);
}
