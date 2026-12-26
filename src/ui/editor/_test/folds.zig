//! Tests: closed folds hide their lines from the rows, follow the edits
//! before them, open when a cursor moves into them, and a click on a
//! fold's mark closes it.

const std = @import("std");
const text = @import("rstd").text;
const core = @import("../../core/__root__.zig");
const folds = @import("../folds.zig");
const icons = @import("../../icons/__root__.zig");
const harness = @import("../../core/_test/harness.zig");
const view_test = @import("view.zig");

const testing = std.testing;
const Fold = folds.Fold;

const sample = [_]Fold{ .{ .row = 2, .last = 10 }, .{ .row = 4, .last = 6 }, .{ .row = 20, .last = 30 } };

fn closedOf(rows: []const u64) folds.Closed {
    var c: folds.Closed = .{};
    for (rows) |r| c.toggle(r);
    return c;
}

test "editor folds: the rows and lines of closed folds" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const c = closedOf(&.{ 2, 4, 20 });
    const h: folds.Hidden = try .init(arena.allocator(), &sample, &c);
    // the fold inside a closed one is hidden with it
    try testing.expectEqual(@as(usize, 2), h.runs.len);
    try testing.expectEqual(@as(u64, 82), h.rows(100));
    try testing.expectEqual(@as(u64, 2), h.lineOf(2));
    try testing.expectEqual(@as(u64, 11), h.lineOf(3));
    try testing.expectEqual(@as(u64, 20), h.lineOf(12));
    try testing.expectEqual(@as(u64, 31), h.lineOf(13));
    try testing.expectEqual(@as(u64, 2), h.rowOf(5));
    try testing.expectEqual(@as(u64, 3), h.rowOf(11));
    try testing.expectEqual(@as(u64, 12), h.rowOf(25));
    try testing.expectEqual(@as(u64, 13), h.rowOf(31));
}

test "editor folds: closed folds follow the edits, and open for a cursor" {
    var buf: text.Buffer = try .initText(testing.allocator, "a\nb\nc\nd\n");
    defer buf.deinit();
    var c = closedOf(&.{ 1, 3 });
    c.follow(&buf, null);
    try buf.replace(.{ .min = 2, .max = 2 }, "x\ny\n");
    // two lines added at row 1: the fold there stays, the one after moves
    c.follow(&buf, 1);
    try testing.expectEqualSlices(u64, &.{ 1, 5 }, c.items());
    try buf.replace(.{ .min = 0, .max = 0 }, "\n");
    c.follow(&buf, null);
    try testing.expectEqual(@as(usize, 0), c.len);

    c = closedOf(&.{ 1, 3 });
    const fs = [_]Fold{ .{ .row = 1, .last = 2 }, .{ .row = 4, .last = 5 } };
    try buf.setSelections(&.{.at(buf.lineStart(2))}, 0);
    // a cursor in the first opens it, and the second is no fold
    c.settle(&fs, &buf);
    try testing.expectEqual(@as(usize, 0), c.len);
}

var given = [_]Fold{ .{ .row = 2, .last = 10 }, .{ .row = 20, .last = 30 } };
fn giveFolds(_: *anyopaque, _: std.mem.Allocator, _: *text.Buffer) std.mem.Allocator.Error!?[]const Fold {
    return &given;
}

/// The box of the line number of `line`, counted from 1.
fn numberBox(fx: *view_test.Fixture, line: u64) ?*core.Box {
    var buf: [32]u8 = undefined;
    const key = std.mem.print(&buf, "##fold_{d}", .{line}) catch return null;
    return harness.findKey(fx.h.state.rootBox() orelse return null, key);
}

test "editor folds: a click on a mark closes the fold, and the cursor going in opens it" {
    var fx: view_test.Fixture = undefined;
    try fx.init(100);
    defer fx.deinit();
    fx.folder = .{ .ctx = &given, .folds = giveFolds };
    _ = try fx.frame(true);
    _ = try fx.frame(true);
    const mark = numberBox(&fx, 3) orelse return error.TestUnexpectedResult;
    try testing.expect(std.mem.endsWith(u8, mark.string, icons.text(.down_caret)));
    const below = (numberBox(&fx, 12) orelse return error.TestUnexpectedResult).rect.min.y;
    const at = mark.rect.center();
    try fx.h.moveMouse(at.x, at.y);
    try fx.h.press(.left);
    _ = try fx.frame(true);
    try fx.h.release(.left);
    _ = try fx.frame(true);
    _ = try fx.frame(true);
    try testing.expect(fx.st.closed.has(2));
    // the click did not move the cursor, and the lines of the fold are not built
    try testing.expectEqual(@as(u64, 0), fx.buf.primarySelection().cursor);
    try testing.expect(numberBox(&fx, 5) == null);
    const closed = numberBox(&fx, 3) orelse return error.TestUnexpectedResult;
    try testing.expect(std.mem.endsWith(u8, closed.string, icons.text(.right_caret)));
    const next = numberBox(&fx, 12) orelse return error.TestUnexpectedResult;
    try testing.expect(next.rect.min.y < below);

    try fx.buf.setSelections(&.{.at(fx.buf.lineStart(2))}, 0);
    try fx.h.push(.{ .kind = .navigate, .delta_unit = .char, .delta_2s32 = .{ .x = 0, .y = 1 } });
    _ = try fx.frame(true);
    _ = try fx.frame(true);
    try testing.expectEqual(@as(u64, 3), fx.buf.lineOf(fx.buf.primarySelection().cursor));
    try testing.expect(!fx.st.closed.has(2));
}
