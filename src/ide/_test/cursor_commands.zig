//! Tests: Ctrl+Alt+Up and Down add cursors in a text tab, and
//! Ctrl+Shift+Alt and the arrows make and grow a column selection (#308).

const std = @import("std");
const core = @import("../../ui/core/__root__.zig");
const frame_test = @import("frame.zig");
const text = @import("rstd").text;

const testing = std.testing;
const Fixture = frame_test.Fixture;
const m = core.wm.modifier;

test "ide cursors: keys add cursors and make a column selection" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "a.zig", .data = "abc\nabc\nabc" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const path = try arena.allocator().print(".zig-cache/tmp/{s}/a.zig", .{tmp.sub_path});

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open", .{ .string = path });
    for (0..3) |_| try f.step();
    const doc = f.frame.documents.find(path) orelse return error.TestUnexpectedResult;
    const buf = &doc.buf;
    try buf.setSelections(&.{.at(5)}, 0);
    try f.key(.down, m.ctrl | m.alt);
    try f.key(.up, m.ctrl | m.alt);
    try testing.expectEqual(@as(usize, 3), buf.selections.items.len);
    for (buf.selections.items, [_]u64{ 1, 5, 9 }) |s, at| try testing.expectEqual(at, s.cursor);

    // from the cursor after the first "a", two columns right and a line down
    try buf.setSelections(&.{.at(1)}, 0);
    try f.key(.right, m.ctrl | m.shift | m.alt);
    try f.key(.right, m.ctrl | m.shift | m.alt);
    try f.key(.down, m.ctrl | m.shift | m.alt);
    try testing.expectEqual(@as(usize, 2), buf.selections.items.len);
    try testing.expectEqual(text.Selection{ .mark = 1, .cursor = 3 }, buf.selections.items[0]);
    try testing.expectEqual(text.Selection{ .mark = 5, .cursor = 7 }, buf.selections.items[1]);
    // a selection made otherwise begins a new one
    try buf.setSelections(&.{.at(9)}, 0);
    try f.key(.up, m.ctrl | m.shift | m.alt);
    try testing.expectEqual(@as(usize, 2), buf.selections.items.len);
    try testing.expectEqual(text.Selection{ .mark = 5, .cursor = 5 }, buf.selections.items[0]);
}
