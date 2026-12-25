//! Tests: row blocks, a scroll bar's arrows and scroller, and a scroll
//! list scrolled by the wheel and navigated by the keyboard.

const std = @import("std");
const core = @import("../../core/__root__.zig");
const harness = @import("../../core/_test/harness.zig");
const w = @import("../__root__.zig");

const testing = std.testing;
const ef = core.event_flag;
const flag = core.box_flag;
const Harness = harness.Harness;
const ScrollPt = core.ScrollPt;

test "widgets: rows and items through blocks of rows" {
    // items 0 to 2 a row each, items 3 and 4 three rows each, then 5 a row
    const blocks = [_]w.ScrollListRowBlock{
        .{ .row_count = 3, .item_count = 3 },
        .{ .row_count = 6, .item_count = 2 },
        .{ .row_count = 1, .item_count = 1 },
    };
    try testing.expectEqual(@as(u64, 2), w.scrollListRowFromItem(&blocks, 2));
    try testing.expectEqual(@as(u64, 6), w.scrollListRowFromItem(&blocks, 4));
    try testing.expectEqual(@as(u64, 9), w.scrollListRowFromItem(&blocks, 5));
    try testing.expectEqual(@as(u64, 0), w.scrollListRowFromItem(&blocks, 6));
    // a row gives the first item of its block
    try testing.expectEqual(@as(u64, 3), w.scrollListItemFromRow(&blocks, 7));
    try testing.expectEqual(@as(u64, 5), w.scrollListItemFromRow(&blocks, 9));
    try testing.expectEqual(@as(u64, 0), w.scrollListItemFromRow(&blocks, 10));
}

/// Child `i` of `box`.
fn child(box: *core.Box, i: usize) !*core.Box {
    var c = box.first;
    for (0..i) |_| c = (c orelse return error.TestUnexpectedResult).next;
    return c orelse error.TestUnexpectedResult;
}

const Bar = struct { pt: ScrollPt, container: *core.Box };

/// A vertical bar 20 wide and 200 tall at 0, 0, over indices 0 to 100 with
/// 10 in view; its arrows are 20 tall.
fn barFrame(h: *Harness, pt: ScrollPt, range: core.RangeI64) !Bar {
    const ui = try h.begin();
    _ = try ui.push(.pref_height, .px(200, 1));
    const out = try w.scrollBar(ui, .y, .px(20, 1), pt, range, 10);
    _ = ui.pop(.pref_height);
    const root = ui.rootBox() orelse return error.TestUnexpectedResult;
    try h.end();
    return .{ .pt = out, .container = root.last orelse return error.TestUnexpectedResult };
}

test "widgets: a scroll bar's arrows step while held; its scroller drags" {
    var h: Harness = .init(null);
    defer h.deinit();
    const range: core.RangeI64 = .{ .min = 0, .max = 100 };
    var bar = try barFrame(&h, .{}, range);
    try harness.expectRect(.{ 0, 0, 20, 200 }, bar.container);

    // the down arrow, held for two frames, then released
    try h.moveMouse(10, 190);
    try h.press(.left);
    bar = try barFrame(&h, bar.pt, range);
    bar = try barFrame(&h, bar.pt, range);
    try h.release(.left);
    bar = try barFrame(&h, bar.pt, range);
    try testing.expectEqual(@as(i64, 2), bar.pt.idx);
    bar = try barFrame(&h, bar.pt, range);
    try testing.expectEqual(@as(i64, 2), bar.pt.idx);

    // the up arrow, past the start: clamped
    try h.moveMouse(10, 10);
    for (0..4) |_| {
        try h.press(.left);
        bar = try barFrame(&h, bar.pt, range);
        try h.release(.left);
        bar = try barFrame(&h, bar.pt, range);
    }
    try testing.expectEqual(@as(i64, 0), bar.pt.idx);

    // the scroller, dragged 50 down: as far as 50 is of the space it moves in
    const area = try child(bar.container, 1);
    const scroller = try child(area, 1);
    const space = @floor(area.rect.size().y) - @floor(scroller.rect.size().y);
    try h.moveMouse(10, scroller.rect.min.y + 2);
    try h.press(.left);
    bar = try barFrame(&h, bar.pt, range);
    try h.moveMouse(10, scroller.rect.min.y + 52);
    bar = try barFrame(&h, bar.pt, range);
    try testing.expectEqual(@as(i64, @intFromFloat(50 / space * 100)), bar.pt.idx);
    try testing.expectEqual(@as(f32, 0), bar.pt.off);
    try h.release(.left);
    _ = try barFrame(&h, bar.pt, range);
}

test "widgets: a scroll bar over one index is disabled" {
    var h: Harness = .init(null);
    defer h.deinit();
    const bar = try barFrame(&h, .{}, .{ .min = 3, .max = 3 });
    const min_arrow = try child(bar.container, 0);
    try testing.expect(min_arrow.has(flag.disabled));
    // no space before or after the scroller
    try testing.expectEqual(@as(u64, 1), (try child(bar.container, 1)).child_count);
}

const List = struct { sl: w.ScrollList, rows: u64 };

/// A list 200 by 100 of 100 items, rows 20 tall, cursor and mark from row
/// 1 (item 0), with the active focus; a button per row in view.
fn listFrame(h: *Harness, pt: *ScrollPt, cursor: *w.ScrollListPoint, mark: *w.ScrollListPoint) !List {
    const ui = try h.begin();
    _ = try ui.push(.focus_hot, .on);
    defer _ = ui.pop(.focus_hot);
    _ = try ui.push(.focus_active, .on);
    defer _ = ui.pop(.focus_active);
    const params: w.ScrollListParams = .{
        .flags = .{ .nav = true, .snap = true },
        .dim_px = .{ .x = 200, .y = 100 },
        .row_height_px = 20,
        .cursor_range = .{ .{ .min = 0, .max = 0 }, .{ .min = 0, .max = 100 } },
        .item_range = .{ .min = 0, .max = 100 },
        .cursor_min_is_empty_selection = .{ false, true },
    };
    const sl = try w.scrollListBegin(ui, &params, pt, cursor, mark);
    var rows: u64 = 0;
    var i = sl.visible_row_range.min;
    while (i < sl.visible_row_range.max) : (i += 1) {
        _ = try w.button(ui, try ui.buildArena().print("item {d}", .{i}));
        rows += 1;
    }
    sl.end(ui);
    try h.end();
    // the caller animates the offset left by a move to 0; here at once
    pt.off = 0;
    return .{ .sl = sl, .rows = rows };
}

fn nav(h: *Harness, dy: i32, unit: core.DeltaUnit, flags: core.EventFlags) !void {
    try h.push(.{ .kind = .navigate, .delta_2s32 = .{ .x = 0, .y = dy }, .delta_unit = unit, .flags = flags });
}

test "widgets: a scroll list builds the rows in view, scrolls, and follows its cursor" {
    var h: Harness = .init(null);
    defer h.deinit();
    var pt: ScrollPt = .{};
    var cursor: w.ScrollListPoint = .{ 0, 1 };
    var mark: w.ScrollListPoint = cursor;
    var l = try listFrame(&h, &pt, &cursor, &mark);
    // five rows fit; one more is built for a part row
    try testing.expectEqual(core.RangeI64{ .min = 0, .max = 6 }, l.sl.visible_row_range);
    try testing.expectEqual(@as(u64, 6), l.rows);

    // the wheel: three steps of 40
    try h.moveMouse(50, 50);
    try h.push(.{ .kind = .scroll, .delta_2f32 = .{ .x = 0, .y = 120 } });
    l = try listFrame(&h, &pt, &cursor, &mark);
    try testing.expectEqual(@as(i64, 3), pt.idx);
    l = try listFrame(&h, &pt, &cursor, &mark);
    try testing.expectEqual(core.RangeI64{ .min = 3, .max = 9 }, l.sl.visible_row_range);

    // down from item 0, with the mark kept: the view keeps it and three
    // items after it in view
    for (0..9) |_| try nav(&h, 1, .char, ef.keep_mark);
    l = try listFrame(&h, &pt, &cursor, &mark);
    try testing.expect(l.sl.cursor_moved);
    try testing.expectEqual(w.ScrollListPoint{ 0, 10 }, cursor);
    try testing.expectEqual(w.ScrollListPoint{ 0, 1 }, mark);
    try testing.expectEqual(@as(i64, 6), pt.idx);

    // home skips the empty selection; up from there wraps to the end
    try nav(&h, -1, .whole, 0);
    l = try listFrame(&h, &pt, &cursor, &mark);
    try testing.expectEqual(w.ScrollListPoint{ 0, 1 }, cursor);
    try testing.expectEqual(cursor, mark);
    try testing.expectEqual(@as(i64, 0), pt.idx);
    try nav(&h, -1, .char, 0);
    try nav(&h, -1, .char, 0);
    l = try listFrame(&h, &pt, &cursor, &mark);
    try testing.expectEqual(w.ScrollListPoint{ 0, 100 }, cursor);
    // the last item, 99, with three after it in view
    try testing.expectEqual(@as(i64, 96), pt.idx);

    // a page down from the top: the rows in view less three
    try nav(&h, -1, .whole, 0);
    try nav(&h, 1, .page, 0);
    l = try listFrame(&h, &pt, &cursor, &mark);
    try testing.expectEqual(w.ScrollListPoint{ 0, 3 }, cursor);

    // without the active focus, the keys are not taken
    try nav(&h, 1, .char, 0);
    const ui = try h.begin();
    const params: w.ScrollListParams = .{ .flags = .{ .nav = true }, .dim_px = .{ .x = 200, .y = 100 }, .row_height_px = 20, .cursor_range = .{ .{}, .{ .max = 100 } }, .item_range = .{ .max = 100 } };
    const sl = try w.scrollListBegin(ui, &params, &pt, &cursor, &mark);
    sl.end(ui);
    try h.end();
    try testing.expect(!sl.cursor_moved);
    try testing.expectEqual(w.ScrollListPoint{ 0, 3 }, cursor);
}
