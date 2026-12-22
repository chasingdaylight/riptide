//! Tests: a file opened in a text tab takes typing and Return, its tab is
//! marked until it is saved, and it is saved in its line endings.

const std = @import("std");
const frame_test = @import("frame.zig");
const text_view = @import("../text_view.zig");
const core = @import("../../ui/core/__root__.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const m = core.wm.modifier;

test "ide text: a file opens, is edited, marked and saved as it was" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "a.txt", .data = "one\r\ntwo\r\n" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const path = try arena.allocator().print(".zig-cache/tmp/{s}/a.txt", .{tmp.sub_path});

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open", .{ .string = path });
    for (0..3) |_| try f.step();
    const panel = f.frame.tree.focused;
    const tab = panel.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(text_view.name, tab.view);
    try testing.expectEqualStrings("a.txt", try text_view.title(arena.allocator(), tab, &f.frame));

    try f.typeText("x");
    try f.h.push(.{ .kind = .press, .key = .@"return" });
    try f.h.push(.{ .kind = .text, .string = "\n" });
    try f.step();
    try f.step();
    const doc = f.frame.documents.find(path) orelse return error.TestUnexpectedResult;
    const now = try doc.buf.slice(arena.allocator(), .{ .min = 0, .max = doc.buf.len() });
    try testing.expectEqualStrings("x\r\none\r\ntwo\r\n", now);
    try testing.expectEqualStrings("a.txt *", try text_view.title(arena.allocator(), tab, &f.frame));

    try f.key(.s, m.ctrl);
    try testing.expectEqualStrings("a.txt", try text_view.title(arena.allocator(), tab, &f.frame));
    const saved = try tmp.dir.readFileAlloc(io, "a.txt", arena.allocator(), .limited(1 << 10));
    try testing.expectEqualStrings("x\r\none\r\ntwo\r\n", saved);

    // undo takes the steps back, and the file opened again is the same tab
    try f.key(.z, m.ctrl);
    try f.key(.z, m.ctrl);
    try testing.expectEqual(@as(u64, 10), doc.buf.len());
    try f.frame.queue.push("open", .{ .string = path });
    try f.step();
    try testing.expectEqual(@as(usize, 1), panel.tabs.items.len);
}
