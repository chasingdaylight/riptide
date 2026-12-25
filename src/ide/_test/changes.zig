//! Tests: a document keeps its text as it was opened and as it was last
//! saved, against which its lines are told changed.

const std = @import("std");
const frame_test = @import("frame.zig");
const LineState = @import("rstd").text.Snapshot.LineState;

const testing = std.testing;
const Fixture = frame_test.Fixture;
const m = @import("../../ui/core/__root__.zig").wm.modifier;

test "ide changes: lines changed since the file was opened and since it was saved" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "a.txt", .data = "a\nb\n" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const path = try a.print(".zig-cache/tmp/{s}/a.txt", .{tmp.sub_path});

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open", .{ .string = path });
    for (0..3) |_| try f.step();
    const doc = f.frame.documents.find(path) orelse return error.TestUnexpectedResult;
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expect(doc.saved == null);

    try f.typeText("x");
    var st: [1]LineState = undefined;
    doc.opened.lineStates(&doc.buf, 0, &st);
    try testing.expect(st[0].changed);
    try f.frame.queue.push("save", .{ .tab = tab.id });
    try f.step();
    const saved = doc.saved orelse return error.TestUnexpectedResult;
    saved.lineStates(&doc.buf, 0, &st);
    try testing.expect(!st[0].changed);
    // undone: changed against the save, the same as when it was opened
    try f.key(.z, m.ctrl);
    saved.lineStates(&doc.buf, 0, &st);
    try testing.expect(st[0].changed);
    doc.opened.lineStates(&doc.buf, 0, &st);
    try testing.expect(!st[0].changed);
}
