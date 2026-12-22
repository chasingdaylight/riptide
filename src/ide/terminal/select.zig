//! What the mouse does to a terminal's selection (#359): a press begins
//! one, by cells, by words after a double click or by lines after a
//! triple; Shift and a press extends it; a drag past the top or the bottom
//! of the view scrolls it.
const std = @import("std");
const rstd = @import("rstd");
const ui = @import("../../ui/__root__.zig");
const Terminals = @import("Terminals.zig");

const core = ui.core;
const sf = core.signal_flag;
const vt = rstd.vt;
const Selection = vt.Selection;

/// The time between lines while a drag past the view scrolls it.
pub const scroll_step_us: u64 = 50_000;

/// The cells of the terminal's grid under points of the window.
pub const GridAt = struct {
    origin: core.PointF32,
    pad: f32,
    char_w: f32,
    line_h: f32,
    /// The line of the history and the screen shown first, and how many are.
    first: usize,
    rows: usize,
    columns: u16,

    /// The cell under `p`, or the nearest.
    pub fn cell(self: GridAt, p: core.PointF32) Selection.Point {
        const at = p.sub(self.origin);
        const last_row: f32 = @floatFromInt(self.rows -| 1);
        const last_column: f32 = @floatFromInt(self.columns -| 1);
        const r: usize = @intFromFloat(std.math.clamp(@floor((at.y - self.pad) / self.line_h), 0, last_row));
        const c: u16 = @intFromFloat(std.math.clamp(@floor((at.x - self.pad) / self.char_w), 0, last_column));
        return .{ .line = self.first + r, .column = c };
    }
};

/// Scrolls the view of `session` while a drag holds the mouse above or
/// below the rows (`top`, `bottom`), a line every `scroll_step_us`, more
/// the farther it is; returns when the next step is due, if one can be.
pub fn dragScroll(session: *Terminals.Session, sig: core.Signal, mouse_y: f32, top: f32, bottom: f32, line_h: f32, now_us: u64) ?u64 {
    if (!session.selecting or !sig.dragging()) return null;
    const above = session.screen.history.count;
    const up = mouse_y < top;
    if (!up and mouse_y <= bottom) return null;
    if (if (up) session.scroll >= above else session.scroll == 0) return null;
    const since = now_us -| session.drag_scroll_us;
    if (since < scroll_step_us) return scroll_step_us - since;
    session.drag_scroll_us = now_us;
    const over = if (up) top - mouse_y else mouse_y - bottom;
    const n: usize = 1 + @as(usize, @intFromFloat(@min(over / line_h, 100)));
    session.scroll = if (up) @min(session.scroll + n, above) else session.scroll -| n;
    return scroll_step_us;
}

/// A press, a drag and a release on the view (`sig`), at the cells
/// `press` (where the press was) and `mouse` (where the mouse is).
pub fn mouse(session: *Terminals.Session, sig: core.Signal, press: Selection.Point, here: Selection.Point) void {
    const screen = &session.screen;
    if (sig.f & sf.left_pressed != 0) {
        session.unit = if (sig.f & sf.left_triple_clicked != 0) .line else if (sig.f & sf.left_double_clicked != 0) .word else .cell;
        const shift = sig.event_flags & core.wm.modifier.shift != 0;
        if (shift and session.unit == .cell) {
            // from where the selection was begun, or from the cursor
            const cursor: Selection.Point = .{ .line = screen.history.count + screen.cursor.row, .column = screen.cursor.column };
            const anchor = if (session.selection) |sel| sel.anchor else cursor;
            session.selection = .{ .anchor = anchor, .head = press };
        } else {
            const s = Selection.span(screen, press, session.unit);
            session.selection = Selection.between(s, s);
        }
        session.selecting = true;
    }
    if (session.selecting and (sig.dragging() or sig.released())) {
        if (session.selection) |*sel| sel.* = switch (session.unit) {
            .cell => .{ .anchor = sel.anchor, .head = here },
            // the anchor is an end of the span begun on
            .word, .line => Selection.between(Selection.span(screen, sel.anchor, session.unit), Selection.span(screen, here, session.unit)),
        };
    }
    if (session.selecting and sig.released()) {
        session.selecting = false;
        // a click selects nothing, though a double click selects its word
        if (session.selection) |sel| if (session.unit == .cell and sel.empty()) {
            session.selection = null;
        };
    }
}
