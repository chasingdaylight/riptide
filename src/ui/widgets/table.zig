//! Tables: a column of vectors (rows), each a row of cells whose widths are
//! the columns' shares of the table, with boundaries between the columns
//! that a drag moves.
//!
//! After `ui_table_begin`, `ui_table_end`, `ui_named_table_vector_begin`,
//! `ui_table_vector_begin`, `ui_table_vector_end`, `ui_table_cell_begin`,
//! `ui_table_cell_end` and `ui_table_cell_sized_begin`
//! (`src/ui/ui_basic_widgets.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools. What the reference keeps in
//! thread-local variables is the `Table` that `tableBegin` returns.

const std = @import("std");
const core = @import("../core/__root__.zig");
const fnt = @import("rstd").rgl.font.cache;

const Box = core.Box;
const Signal = core.Signal;
const Size = core.Size;
const State = core.State;
const flag = core.box_flag;

/// The narrowest a column is dragged to, in pixels.
const min_column_px = 30;

/// A table being built, from `tableBegin` to `end`.
pub const Table = struct {
    /// The columns' shares, as they were when the table began.
    pcts: []const f32,
    vector_idx: u64 = 0,
    cell_idx: u64 = 0,

    /// `ui_table_end`
    pub fn end(self: *const Table, ui: *State) void {
        _ = self;
        _ = ui.pop(.parent);
    }

    /// A row as wide as the table, keyed by `string`, pushed as parent
    /// (`ui_named_table_vector_begin`).
    pub fn namedVectorBegin(self: *Table, ui: *State, string: []const u8) fnt.Error!*Box {
        _ = try ui.setNext(.pref_width, .pct(1, 0));
        _ = try ui.setNext(.child_layout_axis, .x);
        const vector = try ui.buildBoxFromString(flag.draw_side_bottom, string);
        self.vector_idx += 1;
        self.cell_idx = 0;
        _ = try ui.push(.parent, vector);
        return vector;
    }

    /// A row keyed by the table and its index (`ui_table_vector_begin`).
    pub fn vectorBegin(self: *Table, ui: *State) fnt.Error!*Box {
        const table = ui.top(.parent);
        return self.namedVectorBegin(ui, try ui.buildArena().print("###tbl_vec_{x}_{d}", .{ @intFromPtr(table), self.vector_idx }));
    }

    /// `ui_table_vector_end`; panics without its begin, as `State.rowEnd`.
    pub fn vectorEnd(self: *const Table, ui: *State) Signal {
        _ = self;
        return ui.rowEnd();
    }

    /// The next cell, its column's share of the table wide, or all of it
    /// past the columns (`ui_table_cell_begin`).
    pub fn cellBegin(self: *Table, ui: *State) fnt.Error!*Box {
        const pct = if (self.cell_idx < self.pcts.len) self.pcts[@intCast(self.cell_idx)] else 1;
        return self.cellSizedBegin(ui, .pct(pct, 0));
    }

    /// The next cell, `size` wide, pushed as parent; a line on its left
    /// after the first (`ui_table_cell_sized_begin`). As the reference, its
    /// key has the index of the cell after it.
    pub fn cellSizedBegin(self: *Table, ui: *State, size: Size) fnt.Error!*Box {
        const vector = ui.top(.parent);
        const column = self.cell_idx;
        self.cell_idx += 1;
        _ = try ui.setNext(.pref_width, size);
        _ = try ui.setNext(.child_layout_axis, .x);
        const flags: core.BoxFlags = if (column > 0) flag.draw_side_left else 0;
        const cell = try ui.buildBoxFromPrint(flags, "###tbl_cell_{x}_{d}", .{ @intFromPtr(vector), self.cell_idx });
        _ = try ui.push(.parent, cell);
        return cell;
    }

    /// `ui_table_cell_end`; panics without its begin, as `State.rowEnd`.
    pub fn cellEnd(self: *const Table, ui: *State) Signal {
        _ = self;
        return ui.rowEnd();
    }
};

/// A table keyed by `string`, as tall as its rows, pushed as parent until
/// `end`, with a boundary between each two columns (`ui_table_begin`).
/// Dragging a boundary changes the shares in `column_pcts`, which the
/// caller keeps, keeping each column at least 30 pixels wide; the table's
/// cells take the shares as they were at the begin.
pub fn tableBegin(ui: *State, column_pcts: []f32, string: []const u8) fnt.Error!Table {
    _ = try ui.setNext(.pref_height, .childrenSum(1));
    _ = try ui.setNext(.child_layout_axis, .y);
    const table = try ui.buildBoxFromString(0, string);
    _ = try ui.push(.parent, table);

    // the table's width is all the columns share: the reference's other
    // case, a table laid out across, cannot happen
    const dim = table.rect.size();
    var x_off = if (column_pcts.len > 0) column_pcts[0] * dim.x else 0;
    for (1..column_pcts.len) |column| {
        const rect: core.Bounds = .{ .min = .{ .x = x_off - 3, .y = 0 }, .max = .{ .x = x_off + 3, .y = dim.y } };
        x_off += column_pcts[column] * dim.x;
        _ = try ui.pushRect(rect);
        defer _ = ui.popRect();
        _ = try ui.setNext(.hover_cursor, .left_right);
        const box = try ui.buildBoxFromPrint(flag.clickable, "###{s}_boundary_{d}", .{ table.string, column });
        const sig = ui.signalFromBox(box);
        if (!sig.dragging()) continue;
        const left = &column_pcts[column - 1];
        const right = &column_pcts[column];
        if (sig.pressed()) {
            const start: [2]f32 = .{ left.*, right.* };
            try ui.storeDragData(std.mem.asBytes(&start));
        }
        const start = std.mem.bytesToValue([2]f32, (try ui.dragData(@sizeOf([2]f32)))[0..@sizeOf([2]f32)]);
        const left_px = @max(min_column_px, start[0] * dim.x + ui.dragDelta().x);
        var left_pct = left_px / dim.x;
        var pct_delta = left_pct - start[0];
        var right_pct = start[1] - pct_delta;
        if (right_pct * dim.x < min_column_px) {
            right_pct = min_column_px / dim.x;
            pct_delta = start[1] - right_pct;
            left_pct = start[0] + pct_delta;
        }
        left.* = left_pct;
        right.* = right_pct;
    }

    return .{ .pcts = try ui.buildArena().dupe(f32, column_pcts) };
}
