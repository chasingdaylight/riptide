//! Tests: a table laid out by its columns' shares, a boundary dragged, and
//! a cell of its own size.

const std = @import("std");
const core = @import("../../core/__root__.zig");
const harness = @import("../../core/_test/harness.zig");
const w = @import("../__root__.zig");

const testing = std.testing;
const flag = core.box_flag;
const Harness = harness.Harness;

/// The cells of the first two rows.
const Cells = [2][3]*core.Box;

/// A table 400 wide at 0, 0 of three rows of three cells, 30 tall.
fn frame(h: *Harness, pcts: []f32) !Cells {
    const ui = try h.begin();
    _ = try ui.setNext(.pref_width, .px(400, 1));
    var t = try w.tableBegin(ui, pcts, "tbl");
    var cells: Cells = undefined;
    for (0..3) |row| {
        _ = try t.vectorBegin(ui);
        for (0..3) |col| {
            const cell = try t.cellBegin(ui);
            if (row < 2) cells[row][col] = cell;
            _ = try ui.setNext(.pref_width, .pct(1, 0));
            _ = try w.label(ui, "cell");
            _ = t.cellEnd(ui);
        }
        _ = t.vectorEnd(ui);
    }
    t.end(ui);
    try h.end();
    return cells;
}

test "widgets: a table's cells take their columns' shares; a boundary drags" {
    var h: Harness = .init(null);
    defer h.deinit();
    var pcts = [_]f32{ 0.25, 0.25, 0.5 };
    _ = try frame(&h, &pcts);
    var c = try frame(&h, &pcts);
    try harness.expectRect(.{ 0, 0, 100, 30 }, c[0][0]);
    try harness.expectRect(.{ 100, 30, 200, 60 }, c[1][1]);
    try harness.expectRect(.{ 200, 30, 400, 60 }, c[1][2]);
    try testing.expect(!c[0][0].has(flag.draw_side_left) and c[0][1].has(flag.draw_side_left));
    const row = c[0][0].parent orelse return error.TestUnexpectedResult;
    try testing.expect(row.has(flag.draw_side_bottom));
    const row1 = c[1][0].parent orelse return error.TestUnexpectedResult;
    try testing.expect(!row.key.eql(row1.key));

    // the first boundary, 40 right
    try h.moveMouse(101, 45);
    try h.press(.left);
    _ = try frame(&h, &pcts);
    try testing.expectEqual(core.wm.Cursor.left_right, h.state.output.cursor);
    try h.moveMouse(141, 45);
    _ = try frame(&h, &pcts);
    try testing.expectApproxEqAbs(@as(f32, 0.35), pcts[0], 0.0001);
    try testing.expectApproxEqAbs(@as(f32, 0.15), pcts[1], 0.0001);
    try testing.expectEqual(@as(f32, 0.5), pcts[2]);
    c = try frame(&h, &pcts);
    try harness.expectRect(.{ 140, 0, 200, 30 }, c[0][1]);

    // past where the next column would be narrower than 30 pixels
    try h.moveMouse(191, 45);
    _ = try frame(&h, &pcts);
    try testing.expectApproxEqAbs(@as(f32, 0.425), pcts[0], 0.0001);
    try testing.expectApproxEqAbs(@as(f32, 0.075), pcts[1], 0.0001);
    try h.release(.left);
    _ = try frame(&h, &pcts);

    // and the first, left past 30 pixels
    try h.moveMouse(170, 45);
    try h.press(.left);
    _ = try frame(&h, &pcts);
    try h.moveMouse(0, 45);
    _ = try frame(&h, &pcts);
    try testing.expectApproxEqAbs(@as(f32, 0.075), pcts[0], 0.0001);
    try testing.expectApproxEqAbs(@as(f32, 0.425), pcts[1], 0.0001);
    try h.release(.left);
    _ = try frame(&h, &pcts);
}

test "widgets: a cell of its own size, and cells past the columns" {
    var h: Harness = .init(null);
    defer h.deinit();
    var pcts = [_]f32{1};
    var cells: [3]*core.Box = undefined;
    for (0..2) |_| {
        const ui = try h.begin();
        _ = try ui.setNext(.pref_width, .px(300, 1));
        var t = try w.tableBegin(ui, &pcts, "one column");
        _ = try t.vectorBegin(ui);
        cells[0] = try t.cellSizedBegin(ui, .px(50, 1));
        _ = t.cellEnd(ui);
        cells[1] = try t.cellBegin(ui);
        _ = t.cellEnd(ui);
        cells[2] = try t.cellBegin(ui);
        _ = t.cellEnd(ui);
        _ = t.vectorEnd(ui);
        t.end(ui);
        try h.end();
    }
    // the second and third have no column: all of the table each, shrunk
    // to fit beside the first
    try harness.expectRect(.{ 0, 0, 50, 30 }, cells[0]);
    try harness.expectRect(.{ 50, 0, 175, 30 }, cells[1]);
    try harness.expectRect(.{ 175, 0, 300, 30 }, cells[2]);
}
