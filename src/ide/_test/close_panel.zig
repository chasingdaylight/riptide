//! Tests: closing a panel, or resetting the panels, asks first about the
//! files with changes that only the tabs it closes show, in one question,
//! and saves them, gives them up or leaves everything open as answered.

const std = @import("std");
const close_tab = @import("close_tab.zig");
const frame_test = @import("frame.zig");
const panels = @import("../../ui/panels/__root__.zig");
const unsaved = @import("../unsaved.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

/// Opens `path` in a tab of the focused panel and types `text` into it.
fn openAndType(f: *Fixture, path: []const u8, text: []const u8) !void {
    try f.frame.queue.push("open", .{ .string = path });
    for (0..3) |_| try f.step();
    try f.typeText(text);
}

/// A leaf of the tree other than `panel`.
fn otherLeaf(f: *Fixture, panel: *const panels.Panel) !*panels.Panel {
    var it: ?*panels.Panel = f.frame.tree.root;
    while (it) |p| : (it = p.nextPre(f.frame.tree.root)) if (p.isLeaf() and p != panel) return p;
    return error.TestUnexpectedResult;
}

test "ide close panel: what only its tabs show is asked about, kept on cancel, given up on no" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "a.txt", .data = "one\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "b.txt", .data = "two\n" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const path_a = try a.print(".zig-cache/tmp/{s}/a.txt", .{tmp.sub_path});
    const path_b = try a.print(".zig-cache/tmp/{s}/b.txt", .{tmp.sub_path});

    var f: Fixture = undefined;
    const tab = try close_tab.openIn(&f, path_a);
    defer f.deinit();
    try f.typeText("x");
    try openAndType(&f, path_b, "y");
    const panel = tab.panel;
    const id = panel.id;
    // b.txt is shown in another panel too
    const other = try f.frame.tree.openTab(try otherLeaf(&f, panel), tab.view);
    try f.frame.tree.setTabExpr(other, path_b);

    try f.frame.queue.push("close_panel", .{ .panel = id });
    try f.step();
    try testing.expectEqual(@as(?unsaved.Closing, .{ .panel = id }), f.frame.close_asked);
    try testing.expect(f.frame.tree.panelFromId(id) != null);
    try testing.expectEqualStrings("Save the changes to a.txt?", (try unsaved.closeQuestion(&f.frame, .{ .panel = id }, a)) orelse return error.TestUnexpectedResult);

    f.frame.close_asked = null;
    try unsaved.answerClose(&f.frame, .{ .panel = id }, null);
    try f.step();
    try testing.expect(f.frame.tree.panelFromId(id) != null);

    try unsaved.answerClose(&f.frame, .{ .panel = id }, .discard);
    try f.step();
    try testing.expectEqual(@as(?unsaved.Closing, null), f.frame.close_asked);
    try testing.expect(f.frame.tree.panelFromId(id) == null);
    try testing.expect(f.frame.documents.find(path_a) == null);
    try testing.expect(f.frame.documents.find(path_b) != null);
    const kept = try tmp.dir.readFileAlloc(io, "a.txt", a, .limited(1 << 10));
    try testing.expectEqualStrings("one\n", kept);
}

// cspell:ignore xone ytwo
test "ide close panel: resetting the panels asks about every changed file, and yes saves them" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "a.txt", .data = "one\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "b.txt", .data = "two\n" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const path_a = try a.print(".zig-cache/tmp/{s}/a.txt", .{tmp.sub_path});
    const path_b = try a.print(".zig-cache/tmp/{s}/b.txt", .{tmp.sub_path});

    var f: Fixture = undefined;
    _ = try close_tab.openIn(&f, path_a);
    defer f.deinit();
    try f.typeText("x");
    try openAndType(&f, path_b, "y");

    try f.frame.queue.push("reset_to_default_panels", .{});
    try f.step();
    try testing.expectEqual(@as(?unsaved.Closing, .all), f.frame.close_asked);
    try testing.expectEqualStrings("Save the changes to 2 files?", (try unsaved.closeQuestion(&f.frame, .all, a)) orelse return error.TestUnexpectedResult);
    try testing.expect(f.frame.documents.find(path_a) != null);

    f.frame.close_asked = null;
    try unsaved.answerClose(&f.frame, .all, .save);
    try f.step();
    try testing.expect(f.frame.documents.find(path_a) == null);
    try testing.expect(f.frame.documents.find(path_b) == null);
    try testing.expectEqualStrings("xone\n", try tmp.dir.readFileAlloc(io, "a.txt", a, .limited(1 << 10)));
    try testing.expectEqualStrings("ytwo\n", try tmp.dir.readFileAlloc(io, "b.txt", a, .limited(1 << 10)));
}
