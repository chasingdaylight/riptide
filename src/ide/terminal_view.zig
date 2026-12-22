//! The Terminal view (#297): a shell (the command line of the tab's
//! expression, or `cmd.exe`) in the project's folder on a pseudo console,
//! its screen drawn as a grid of cells in the code font, with its colors;
//! the keys go to the shell while the tab has the focus
//! (`terminal/input.zig`), pasting writes the clipboard's text to it, and
//! the wheel scrolls through the lines above the screen. Return starts a
//! shell that ended again.

const std = @import("std");
const rstd = @import("rstd");
const input = @import("terminal/input.zig");
const text_view = @import("text_view.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");
const Pty = @import("terminal/Pty.zig");
const Terminals = @import("terminal/Terminals.zig");

const Allocator = std.mem.Allocator;
const core = ui.core;
const flag = core.box_flag;
const vt = rstd.vt;
const RGBA = core.RGBAf32;
const Bucket = rstd.rgl.drawlist.Bucket;
const FStrList = rstd.rgl.drawlist.FStrList;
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
    if (focused) {
        if (fr.window_focused and !fr.menu_open and !fr.lister.open) fr.terminals.keys_tab = ctx.tab.id;
        try pasteEvents(s, session);
    }

    _ = try s.push(.parent, area);
    defer _ = s.pop(.parent);
    _ = try s.spacer(.px(pad, 1));
    const colors = try Colors.of(s);
    const arena = s.buildArena();
    const params: rstd.rgl.drawlist.FStrParams = .{ .font = font, .raster_flags = s.top(.text_raster_flags), .color = colors.fg, .size = size };
    const first = above - session.scroll;
    const show_cursor = session.scroll == 0 and screen.modes.cursor_visible and session.running();
    // room under the last line for the word that the shell ended
    var rows: [2]usize = .{ 0, screen.rows };
    if (session.exit != null) {
        rows[1] = @min(screen.rows, @as(usize, screen.cursor.row) + 1);
        if (rows[1] == screen.rows) rows[0] = 1;
    }
    for (rows[0]..rows[1]) |r| {
        const cells = screen.line(first + r);
        const cursor: ?u16 = if (show_cursor and r == screen.cursor.row) screen.cursor.column else null;
        const d = try arena.create(RowDraw);
        d.* = .{ .cells = try arena.dupe(vt.Cell, cells), .char_w = char_w, .pad = pad, .colors = colors, .cursor = cursor, .focused = focused };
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

/// Writes what is pasted into the terminal to its shell.
fn pasteEvents(s: *core.State, session: *Terminals.Session) core.Error!void {
    const arena = s.buildArena();
    var it = s.nextEvent(null);
    while (it) |n| : (it = s.nextEvent(n)) {
        if (n.v.kind != .edit or n.v.flags & core.event_flag.paste == 0) continue;
        var bytes: std.ArrayList(u8) = .empty;
        try input.paste(arena, n.v.string, session.screen.modes, &bytes);
        session.send(bytes.items);
        s.eatEvent(n);
    }
}

/// The colors of the cells: the theme's text and background for the
/// default ones, xterm's for the rest.
const Colors = struct {
    fg: RGBA,
    bg: RGBA,
    cursor: RGBA,

    fn of(s: *core.State) core.Error!Colors {
        return .{
            .fg = try s.colorFromName("text"),
            .bg = try s.colorFromName("background"),
            .cursor = try s.colorFromName("cursor"),
        };
    }

    fn rgb(c: vt.Color, default: RGBA, bright: bool) RGBA {
        return switch (c) {
            .default => default,
            .index => |i| linear(vt.paletteRgb(if (bright and i < 8) i + 8 else i)),
            .rgb => |v| linear(v),
        };
    }

    /// The foreground and background of `style`.
    fn pair(self: Colors, style: vt.Style) [2]RGBA {
        var fg = rgb(style.fg, self.fg, style.bold);
        var bg = rgb(style.bg, self.bg, false);
        if (style.inverse) std.mem.swap(RGBA, &fg, &bg);
        if (style.faint) fg.a *= 0.6;
        if (style.hidden) fg = bg;
        return .{ fg, bg };
    }
};

fn linear(v: [3]u8) RGBA {
    return ui.themes.patterns.linear(@as(u32, v[0]) << 24 | @as(u32, v[1]) << 16 | @as(u32, v[2]) << 8 | 0xff);
}

/// A row of cells: its backgrounds and the cursor drawn under its text.
const RowDraw = struct {
    cells: []const vt.Cell,
    char_w: f32,
    pad: f32,
    colors: Colors,
    cursor: ?u16,
    focused: bool,

    /// The row's text, in runs of one color.
    fn fstrs(self: *const RowDraw, arena: Allocator, params: rstd.rgl.drawlist.FStrParams) Allocator.Error!FStrList {
        var out: FStrList = .empty;
        var i: usize = 0;
        while (i < self.cells.len) {
            const color = self.fgAt(i);
            var bytes: std.ArrayList(u8) = .empty;
            var j = i;
            while (j < self.cells.len and self.fgAt(j).equals(color)) : (j += 1) {
                var buf: [4]u8 = undefined;
                const c = self.cells[j].char;
                const n = std.unicode.utf8Encode(if (c < 0x20) ' ' else c, &buf) catch blk: {
                    buf[0] = '?';
                    break :blk 1;
                };
                try bytes.appendSlice(arena, buf[0..n]);
            }
            try out.pushNew(arena, params, .{ .color = color }, bytes.items);
            i = j;
        }
        return out;
    }

    fn fgAt(self: *const RowDraw, i: usize) RGBA {
        const pair = self.colors.pair(self.cells[i].style);
        // the character under a block cursor in the background's color
        if (self.focused) if (self.cursor) |c| if (c == i) return pair[1];
        return pair[0];
    }

    fn draw(box: *core.Box, bucket: *Bucket, arena: Allocator, user_data: ?*anyopaque) rstd.rgl.font.cache.Error!void {
        const self: *const RowDraw = @ptrCast(@alignCast(user_data orelse return));
        const r = box.rect;
        const x0 = r.min.x + self.pad;
        var i: usize = 0;
        while (i < self.cells.len) {
            const bg = self.colors.pair(self.cells[i].style)[1];
            var j = i + 1;
            while (j < self.cells.len and self.colors.pair(self.cells[j].style)[1].equals(bg)) j += 1;
            if (!bg.equals(self.colors.bg)) {
                const a = x0 + @as(f32, @floatFromInt(i)) * self.char_w;
                const b = x0 + @as(f32, @floatFromInt(j)) * self.char_w;
                _ = try bucket.rect(arena, .{ .min = .{ .x = @floor(a), .y = r.min.y }, .max = .{ .x = @floor(b), .y = r.max.y } }, bg, 0, 0, 1);
            }
            i = j;
        }
        const c = self.cursor orelse return;
        const a = @floor(x0 + @as(f32, @floatFromInt(c)) * self.char_w);
        const b = @floor(a + self.char_w);
        // a block when focused, an outline when not
        _ = try bucket.rect(arena, .{ .min = .{ .x = a, .y = r.min.y }, .max = .{ .x = b, .y = r.max.y } }, self.colors.cursor, 0, if (self.focused) 0 else 1, 1);
    }
};
