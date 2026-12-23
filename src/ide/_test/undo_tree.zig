//! Tests: a text tab's history is a tree (#381): an edit after an undo
//! keeps the old branch, which Older Text State and the Undo Tree view
//! reach.

const std = @import("std");
const availability = @import("../availability.zig");
const core = @import("../../ui/core/__root__.zig");
const frame_test = @import("frame.zig");
const Availability = @import("../../ui/commands/Availability.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const m = core.wm.modifier;

test "ide undo tree: an edit after an undo keeps the branch undone" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "a.zig", .data = "" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const path = try a.print(".zig-cache/tmp/{s}/a.zig", .{tmp.sub_path});

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open", .{ .string = path });
    for (0..3) |_| try f.step();
    const doc = f.frame.documents.find(path) orelse return error.TestUnexpectedResult;
    const tab = (f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult).id;
    const avail: ?Availability = availability.of(&f.frame);
    try testing.expect(!Availability.of(avail, "older_text_state").enabled);
    try f.typeText("a");
    try f.key(.z, m.ctrl);
    try f.typeText("b");
    try testing.expectEqualStrings("b", try doc.buf.slice(a, .{ .max = doc.buf.len() }));
    try testing.expect(!Availability.of(avail, "newer_text_state").enabled);
    try f.frame.queue.push("older_text_state", .{ .tab = tab });
    try f.step();
    try testing.expectEqualStrings("a", try doc.buf.slice(a, .{ .max = doc.buf.len() }));
    try testing.expect(Availability.of(avail, "newer_text_state").enabled);
    try f.frame.queue.push("newer_text_state", .{ .tab = tab });
    try f.step();
    try testing.expectEqualStrings("b", try doc.buf.slice(a, .{ .max = doc.buf.len() }));
}

test "ide undo tree: the view's rows go to their state" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "a.zig", .data = "" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const path = try a.print(".zig-cache/tmp/{s}/a.zig", .{tmp.sub_path});

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open", .{ .string = path });
    for (0..3) |_| try f.step();
    const doc = f.frame.documents.find(path) orelse return error.TestUnexpectedResult;
    const tab = (f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult).id;
    try testing.expectEqual(tab, f.frame.last_text_tab);
    try f.typeText("a");
    try f.key(.z, m.ctrl);
    try f.typeText("b");
    // the view opened beside the text, in its panel, follows that tab
    try f.frame.queue.push("undo_tree", .{});
    for (0..3) |_| try f.step();
    try f.frame.queue.push("go_to_text_state", .{ .tab = tab, .string = "1" });
    try f.step();
    try testing.expectEqualStrings("a", try doc.buf.slice(a, .{ .max = doc.buf.len() }));
    try f.frame.queue.push("go_to_text_state", .{ .tab = tab, .string = "0" });
    try f.step();
    try testing.expectEqual(@as(u64, 0), doc.buf.len());
}
