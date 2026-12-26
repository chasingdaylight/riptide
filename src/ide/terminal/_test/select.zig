//! Tests: what the mouse does to a terminal's selection, by its signals.

const std = @import("std");
const rstd = @import("rstd");
const core = @import("../../../ui/core/__root__.zig");
const select = @import("../select.zig");
const Terminals = @import("../Terminals.zig");

const testing = std.testing;
const sf = core.signal_flag;
const Point = rstd.vt.Selection.Point;

fn sessionOf(columns: u16, rows: u16, output: []const u8) !Terminals.Session {
    const screen = try testing.allocator.create(rstd.vt.Screen);
    errdefer testing.allocator.destroy(screen);
    screen.* = try .init(testing.allocator, columns, rows, 50);
    screen.feed(output);
    return .{ .tab = 1, .screen = screen };
}

fn end(s: *const Terminals.Session) void {
    s.screen.deinit();
    testing.allocator.destroy(s.screen);
}

fn sig(f: core.SignalFlags, mods: core.wm.Modifiers) core.Signal {
    return .{ .box = undefined, .f = f, .event_flags = mods };
}

fn pt(line: usize, column: u16) Point {
    return .{ .line = line, .column = column };
}

fn expectSelected(s: *const Terminals.Session, want: ?[]const u8) !void {
    const got = try s.selectedText(testing.allocator);
    defer if (got) |g| testing.allocator.free(g);
    if (want) |w| try testing.expectEqualStrings(w, got orelse return error.TestExpectedEqual) else try testing.expect(got == null);
}

/// A press at `at` with `f`, a drag to `to`, and the release there.
fn click(s: *Terminals.Session, f: core.SignalFlags, mods: core.wm.Modifiers, at: Point, to: Point) void {
    select.mouse(s, sig(sf.left_pressed | sf.left_dragging | f, mods), at, at);
    select.mouse(s, sig(sf.left_dragging, 0), at, to);
    select.mouse(s, sig(sf.left_released, 0), at, to);
}

test "ide terminal select: a double click selects a word, a triple a line; a drag grows by them" {
    var s = try sessionOf(12, 3, "foo bar.baz quux\r\nx");
    defer end(&s);
    // "foo bar.baz " wrapped into "quux"
    click(&s, sf.left_double_clicked, 0, pt(0, 5), pt(0, 5));
    try expectSelected(&s, "bar");
    click(&s, sf.left_double_clicked, 0, pt(0, 5), pt(1, 1));
    try expectSelected(&s, "bar.baz quux");
    // back past where it began, the first word stays whole
    select.mouse(&s, sig(sf.left_pressed | sf.left_dragging | sf.left_double_clicked, 0), pt(0, 5), pt(0, 5));
    select.mouse(&s, sig(sf.left_dragging, 0), pt(0, 5), pt(0, 1));
    try expectSelected(&s, "foo bar");
    select.mouse(&s, sig(sf.left_released, 0), pt(0, 5), pt(0, 1));
    click(&s, sf.left_triple_clicked | sf.left_double_clicked, 0, pt(1, 2), pt(1, 2));
    try expectSelected(&s, "foo bar.baz quux");
    // a one-letter word stays selected; a click selects nothing
    click(&s, sf.left_double_clicked, 0, pt(2, 0), pt(2, 0));
    try expectSelected(&s, "x");
    click(&s, 0, 0, pt(2, 0), pt(2, 0));
    try expectSelected(&s, null);
}

test "ide terminal select: Shift and a press extends the selection, or selects from the cursor" {
    var s = try sessionOf(12, 3, "foo bar.baz quux\r\nx");
    defer end(&s);
    const shift = core.wm.modifier.shift;
    click(&s, 0, 0, pt(0, 0), pt(0, 2));
    try expectSelected(&s, "foo");
    click(&s, 0, shift, pt(1, 3), pt(1, 3));
    try expectSelected(&s, "foo bar.baz quux");
    s.selection = null;
    // the cursor is after the x
    click(&s, 0, shift, pt(0, 4), pt(0, 4));
    try expectSelected(&s, "bar.baz quux\nx");
}

test "ide terminal select: a drag past the view scrolls it a line a step, more the farther" {
    var lines: std.ArrayList(u8) = .empty;
    defer lines.deinit(testing.allocator);
    for (0..10) |i| try lines.print(testing.allocator, "{d}\r\n", .{i});
    var s = try sessionOf(10, 2, lines.items);
    defer end(&s);
    const above = s.screen.history.count;
    try testing.expectEqual(@as(usize, 9), above);
    const drag = sig(sf.left_dragging, 0);
    // not while no selection is being made
    try testing.expectEqual(@as(?u64, null), select.dragScroll(&s, drag, -5, 0, 40, 20, 1_000_000));
    s.selecting = true;
    try testing.expectEqual(@as(?u64, select.scroll_step_us), select.dragScroll(&s, drag, -5, 0, 40, 20, 1_000_000));
    try testing.expectEqual(@as(usize, 1), s.scroll);
    // the next step is not due yet
    try testing.expectEqual(@as(?u64, 40_000), select.dragScroll(&s, drag, -5, 0, 40, 20, 1_010_000));
    try testing.expectEqual(@as(usize, 1), s.scroll);
    _ = select.dragScroll(&s, drag, -45, 0, 40, 20, 1_060_000);
    try testing.expectEqual(@as(usize, 4), s.scroll);
    // below, down again; inside, nothing
    _ = select.dragScroll(&s, drag, 100, 0, 40, 20, 1_120_000);
    try testing.expectEqual(@as(usize, 0), s.scroll);
    try testing.expectEqual(@as(?u64, null), select.dragScroll(&s, drag, 20, 0, 40, 20, 1_200_000));
    // at the top of the history it stops asking
    s.scroll = above;
    try testing.expectEqual(@as(?u64, null), select.dragScroll(&s, drag, -5, 0, 40, 20, 1_300_000));
}

test "ide terminal select: a new width wraps the lines again, and the selection and the view keep to their text" {
    var s = try sessionOf(8, 2, "1\r\n2\r\n3\r\nabcdefgh\r\nxy");
    defer end(&s);
    // "cdef", on the line of "abcdefgh"
    s.selection = .{ .anchor = pt(3, 2), .head = pt(3, 5) };
    // the view's top line is "2"
    s.scroll = 2;
    try Terminals.resize(&s, .{ .columns = 4, .rows = 2 });
    try expectSelected(&s, "cdef");
    const sel = s.selection orelse return error.TestExpectedSelection;
    try testing.expectEqual(pt(3, 2), sel.ordered()[0]);
    try testing.expectEqual(pt(4, 1), sel.ordered()[1]);
    // the line of "2" is still the view's first
    try testing.expectEqual(@as(usize, 1), s.screen.history.count - s.scroll);
}
