//! The Terminal view (#297): a shell (the command line of the tab's
//! expression, or `cmd.exe`) in the project's folder on a pseudo console,
//! its screen drawn as a grid of cells in the code font, with its colors;
//! the keys go to the shell while the tab has the focus
//! (`terminal/input.zig`), pasting writes the clipboard's text to it, a
//! drag selects text, which Ctrl+Shift+C (or Ctrl+C) copies, and the wheel
//! scrolls through the lines above the screen, which stay in view as more
//! come. The cursor takes the shape the program asks for, and blinks if it
//! asks. Return starts a shell that ended again.

const std = @import("std");
const rstd = @import("rstd");
const input = @import("terminal/input.zig");
const text_view = @import("text_view.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");
const Pty = @import("terminal/Pty.zig");
const Terminals = @import("terminal/Terminals.zig");
const RowDraw = @import("terminal/RowDraw.zig");

const Allocator = std.mem.Allocator;
const core = ui.core;
const flag = core.box_flag;
const vt = rstd.vt;
const Context = ui.panels.View.Context;
const Spec = ui.commands.Spec;

pub const name = "terminal";

pub const specs = [_]Spec{
    .{ .name = "restart_terminal", .display_name = "Restart Terminal", .description = "Starts the shell of the terminal again, if it ended.", .search_tags = "terminal,shell,restart" },
};

/// Restart Terminal, for the tab `tab`.
pub fn restart(fr: *Frame, tab: ui.panels.Panel.Id) Allocator.Error!void {
    const s = fr.terminals.of(tab) orelse return;
    try fr.terminals.restart(s);
}

pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const p = ctx.user orelse return;
    const fr: *Frame = @ptrCast(@alignCast(p));
    const cache = s.font_cache orelse return;
    const font = fr.fonts.code;
    const size = s.top(.font_size);
    const char_w = @max(1, try cache.columnSize(font, size));
    const line_h = @max(1, @ceil(cache.metrics(font, size).lineHeight() * 1.3));
    const pad = @floor(size * 0.5);
    const dim = ctx.rect.size();
    const grid: Pty.Size = .{
        .columns = @intFromFloat(std.math.clamp(@floor((dim.x - pad * 2) / char_w), 1, 1000)),
        .rows = @intFromFloat(std.math.clamp(@floor((dim.y - pad * 2) / line_h), 1, 1000)),
    };
    const session = fr.terminals.of(ctx.tab.id) orelse try fr.terminals.open(ctx.tab.id, grid, if (ctx.tab.expr.len != 0) ctx.tab.expr else Terminals.shell, if (fr.projects.current) |*pr| pr.root else "");
    if (session.failed) return text_view.message(ctx, "The shell could not be started.");
    try Terminals.resize(session, grid);
    const screen = &session.screen;

    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try s.setNext(.pref_height, .pct(1, 0));
    _ = try s.setNext(.child_layout_axis, .y);
    const area = try s.buildBoxFromPrint(flag.clickable | flag.scroll | flag.draw_background, "##terminal_{d}", .{ctx.tab.id});
    _ = try s.push(.focus_active, .on);
    const focused = s.isFocusActive();
    _ = s.pop(.focus_active);
    const sig = s.signalFromBox(area);
    if (sig.pressed()) try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
    const above = screen.history.count;
    if (sig.scroll.y != 0) {
        const step: i64 = @as(i64, sig.scroll.y) * 3;
        session.scroll = @intCast(std.math.clamp(@as(i64, @intCast(session.scroll)) - step, 0, @as(i64, @intCast(above))));
    }
    session.scroll = @min(session.scroll, above);
    const first = above - session.scroll;
    // room under the last line for the word that the shell ended
    var rows: [2]usize = .{ 0, screen.rows };
    if (session.exit != null) {
        rows[1] = @min(screen.rows, @as(usize, screen.cursor.row) + 1);
        if (rows[1] == screen.rows) rows[0] = 1;
    }
    // the cells of points, in the rows as they were laid out
    const grid_at: GridAt = .{ .origin = area.rect.min, .pad = pad, .char_w = char_w, .line_h = line_h, .first = first + rows[0], .rows = rows[1] - rows[0], .columns = screen.columns };
    if (sig.f & core.signal_flag.left_pressed != 0) {
        // where the press was, though the mouse may have moved on in the same frame
        const at = grid_at.cell(s.dragStartMouse());
        session.selection = .{ .anchor = at, .head = at };
        session.selecting = true;
    }
    if (session.selecting and (sig.dragging() or sig.released())) {
        if (session.selection) |*sel| sel.head = grid_at.cell(s.mouse);
    }
    if (session.selecting and sig.released()) {
        session.selecting = false;
        // a click selects nothing
        if (session.selection) |sel| if (sel.empty()) {
            session.selection = null;
        };
    }
    if (focused) {
        if (fr.window_focused and !fr.menu_open and !fr.lister.open) fr.terminals.keys_tab = ctx.tab.id;
        try editEvents(s, session);
    }

    _ = try s.push(.parent, area);
    defer _ = s.pop(.parent);
    _ = try s.spacer(.px(pad, 1));
    const colors = try RowDraw.Colors.of(s);
    const arena = s.buildArena();
    const params: rstd.rgl.drawlist.FStrParams = .{ .font = font, .raster_flags = s.top(.text_raster_flags), .color = colors.fg, .size = size };
    const show_cursor = session.scroll == 0 and screen.modes.cursor_visible and session.running() and cursorOn(fr, session, focused, s.input.now_us);
    for (rows[0]..rows[1]) |r| {
        const cells = screen.line(first + r);
        const cursor: ?u16 = if (show_cursor and r == screen.cursor.row) screen.cursor.column else null;
        const d = try arena.create(RowDraw);
        d.* = .{
            .cells = try arena.dupe(vt.Cell, cells),
            .char_w = char_w,
            .pad = pad,
            .colors = colors,
            .cursor = cursor,
            .shape = screen.modes.cursor_shape,
            .focused = focused,
            .selected = if (session.selection) |sel| sel.columnsOf(first + r, cells.len) else null,
        };
        _ = try s.setNext(.pref_width, .pct(1, 0));
        _ = try s.setNext(.pref_height, .px(line_h, 1));
        _ = try s.setNext(.child_layout_axis, .x);
        const row_box = try s.buildBoxFromKey(0, .zero);
        s.equipCustomDraw(row_box, RowDraw.draw, d);
        _ = try s.push(.parent, row_box);
        defer _ = s.pop(.parent);
        _ = try s.spacer(.px(pad, 1));
        _ = try s.setNext(.pref_width, .pct(1, 0));
        _ = try s.setNext(.pref_height, .px(line_h, 1));
        _ = try s.setNext(.text_padding, 0);
        const text_box = try s.buildBoxFromKey(flag.draw_text | flag.disable_text_trunc | flag.disable_id_string, .zero);
        const fs = try d.fstrs(arena, params);
        try s.equipDisplayFstrs(text_box, &fs);
    }
    if (session.exit) |code| {
        _ = try s.setNextTag("weak");
        _ = try s.setNext(.text_padding, pad);
        _ = try ui.widgets.label(s, try arena.print("The shell ended with code {d}. Press Return to start it again.", .{code}));
    }
}

/// The cells of the terminal's grid under points of the window.
const GridAt = struct {
    origin: core.PointF32,
    pad: f32,
    char_w: f32,
    line_h: f32,
    /// The line of the history and the screen shown first, and how many are.
    first: usize,
    rows: usize,
    columns: u16,

    /// The cell under `p`, or the nearest.
    fn cell(self: GridAt, p: core.PointF32) vt.Selection.Point {
        const at = p.sub(self.origin);
        const last_row: f32 = @floatFromInt(self.rows -| 1);
        const last_column: f32 = @floatFromInt(self.columns -| 1);
        const r: usize = @intFromFloat(std.math.clamp(@floor((at.y - self.pad) / self.line_h), 0, last_row));
        const c: u16 = @intFromFloat(std.math.clamp(@floor((at.x - self.pad) / self.char_w), 0, last_column));
        return .{ .line = self.first + r, .column = c };
    }
};

/// Writes what is pasted into the terminal to its shell, and copies the
/// selection (the copy command, Ctrl+Shift+C), which it then lets go.
fn editEvents(s: *core.State, session: *Terminals.Session) core.Error!void {
    const arena = s.buildArena();
    const ef = core.event_flag;
    const m = core.wm.modifier;
    var it = s.nextEvent(null);
    while (it) |n| : (it = s.nextEvent(n)) {
        const ev = n.v;
        const copy_key = ev.kind == .press and ev.key == .c and ev.modifiers & (m.ctrl | m.shift | m.alt) == m.ctrl | m.shift;
        if (copy_key or (ev.kind == .edit and ev.flags & ef.copy != 0 and ev.flags & ef.delete == 0)) {
            if (try session.selectedText(arena)) |text| {
                s.output.clipboard_text = text;
                session.selection = null;
            }
            s.eatEvent(n);
            continue;
        }
        if (ev.kind != .edit or ev.flags & ef.paste == 0) continue;
        var bytes: std.ArrayList(u8) = .empty;
        try input.paste(arena, ev.string, session.screen.modes, &bytes);
        try session.send(bytes.items);
        s.eatEvent(n);
    }
}

/// Whether the cursor shows now: always, unless it blinks while its tab
/// has the keyboard, when the next frame is asked for as it changes.
fn cursorOn(fr: *Frame, session: *const Terminals.Session, focused: bool, now_us: u64) bool {
    const period: u64 = @as(u64, fr.terminals.blink_ms) * 1000;
    if (!session.screen.modes.cursor_blink or !focused or !fr.window_focused or period == 0) return true;
    const t = now_us -| session.blink_from_us;
    fr.redrawIn(period - t % period);
    return t / period % 2 == 0;
}
