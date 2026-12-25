//! Tests: a text tab reads its file again when another program wrote it
//! (#443): at once where it has no changes not saved, and after a question
//! where it has some, which keeps them on No; and as a terminal's program
//! writes to its screen (#722).

const std = @import("std");
const frame_test = @import("frame.zig");

const disk_changes = @import("../disk_changes.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

/// The document's text.
fn textOf(f: *Fixture, a: std.mem.Allocator, path: []const u8) ![]const u8 {
    const doc = f.frame.documents.find(path) orelse return error.TestUnexpectedResult;
    return doc.buf.slice(a, .{ .max = doc.buf.len() });
}

/// Writes `data` to the file as another program would, and looks again.
fn writeOutside(f: *Fixture, tmp: *testing.TmpDir, data: []const u8) !void {
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "a.zig", .data = data });
    f.frame.documents.stale = true;
    for (0..2) |_| try f.step();
}

test "ide disk changes: a tab without changes reads its file again; one with some asks" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "a.zig", .data = "one\n" });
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

    // nothing changed: nothing read
    f.frame.documents.stale = true;
    try f.step();
    try testing.expectEqualStrings("one\n", try textOf(&f, a, path));

    // no changes here: read again, and still saved
    try writeOutside(&f, &tmp, "one\ntwo\n");
    try testing.expectEqualStrings("one\ntwo\n", try textOf(&f, a, path));
    const doc = f.frame.documents.find(path) orelse return error.TestUnexpectedResult;
    try testing.expect(!doc.buf.isModified());
    try testing.expect(f.frame.disk_asked == null);

    // changes here: asked, and Yes reads the file
    try f.typeText("x");
    try writeOutside(&f, &tmp, "three\n");
    try testing.expectEqual(doc, f.frame.disk_asked);
    try f.click(.left, "Yes###popup_yes");
    try testing.expectEqualStrings("three\n", try textOf(&f, a, path));
    try testing.expect(f.frame.disk_asked == null);
    try testing.expect(!doc.buf.isModified());

    // No keeps them, and is not asked again for the same file
    try f.typeText("y");
    try writeOutside(&f, &tmp, "four\n");
    try testing.expectEqual(doc, f.frame.disk_asked);
    try f.click(.left, "No###popup_no");
    try testing.expect(f.frame.disk_asked == null);
    try testing.expect(std.mem.find(u8, try textOf(&f, a, path), "y") != null);
    f.frame.documents.stale = true;
    for (0..2) |_| try f.step();
    try testing.expect(f.frame.disk_asked == null);
}

test "ide disk changes: files are looked at each second while a terminal writes, and once it rests" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const second = disk_changes.watch_us;
    const docs = &f.frame.documents;
    docs.stale = false;
    // nothing written: nothing looked at, no frame asked for
    f.frame.redraw_in_us = null;
    disk_changes.watch(&f.frame, 5 * second);
    try testing.expect(!docs.stale and f.frame.redraw_in_us == null);

    // at once, not again within the second, then again
    for ([_]struct { u64, bool }{ .{ 0, true }, .{ second / 2, false }, .{ second, true } }) |step| {
        f.frame.terminals.wrote = .agent;
        disk_changes.watch(&f.frame, 10 * second + step[0]);
        try testing.expectEqual(step[1], docs.stale);
        try testing.expect(f.frame.redraw_in_us != null);
        docs.stale = false;
    }
    // it rests: a last look, and none after it
    disk_changes.watch(&f.frame, 11 * second + second / 2);
    try testing.expect(!docs.stale);
    disk_changes.watch(&f.frame, 12 * second);
    try testing.expect(docs.stale);
    docs.stale = false;
    disk_changes.watch(&f.frame, 20 * second);
    try testing.expect(!docs.stale);
}
