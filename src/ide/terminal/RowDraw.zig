//! A row of a terminal's cells as the Terminal view draws it: its text in
//! runs of one color, and under it the cells' backgrounds, the selection
//! and the cursor in its shape.
const std = @import("std");
const rstd = @import("rstd");
const ui = @import("../../ui/__root__.zig");
const palette = @import("palette.zig");

const Allocator = std.mem.Allocator;
const core = ui.core;
const vt = rstd.vt;
const RGBA = core.RGBAf32;
const Bucket = rstd.rgl.drawlist.Bucket;
const FStrList = rstd.rgl.drawlist.FStrList;
const RowDraw = @This();

/// The colors of the cells: the theme's text and background for the
/// default ones, its sixteen basic colors (`palette.zig`), and xterm's
/// for the rest.
pub const Colors = struct {
    fg: RGBA,
    bg: RGBA,
    cursor: RGBA,
    selection: RGBA,
    basic: [16]RGBA,

    pub fn of(s: *core.State) core.Error!Colors {
        const bg = try s.colorFromName("background");
        const defaults = palette.defaults(bg.r, bg.g, bg.b);
        var basic: [16]RGBA = undefined;
        for (&basic, palette.names, defaults) |*c, n, d| {
            c.* = if (s.hasColorName(n)) try s.colorFromName(n) else ui.themes.patterns.linear(@as(u32, d) << 8 | 0xff);
        }
        return .{
            .fg = try s.colorFromName("text"),
            .bg = bg,
            .cursor = try s.colorFromName("cursor"),
            .selection = try s.colorFromName("selection"),
            .basic = basic,
        };
    }

    fn rgb(self: *const Colors, c: vt.Color, default: RGBA, bright: bool) RGBA {
        return switch (c) {
            .default => default,
            .index => |i| if (i < 16) self.basic[if (bright and i < 8) i + 8 else i] else linear(vt.paletteRgb(i)),
            .rgb => |v| linear(v),
        };
    }

    /// The foreground and background of `style`.
    pub fn pair(self: *const Colors, style: vt.Style) [2]RGBA {
        var fg = self.rgb(style.fg, self.fg, style.bold);
        var bg = self.rgb(style.bg, self.bg, false);
        if (style.inverse) std.mem.swap(RGBA, &fg, &bg);
        if (style.faint) fg.a *= 0.6;
        if (style.hidden) fg = bg;
        return .{ fg, bg };
    }
};

fn linear(v: [3]u8) RGBA {
    return ui.themes.patterns.linear(@as(u32, v[0]) << 24 | @as(u32, v[1]) << 16 | @as(u32, v[2]) << 8 | 0xff);
}

cells: []const vt.Cell,
char_w: f32,
pad: f32,
colors: Colors,
/// The cursor's column, when it is on this row and shows.
cursor: ?u16,
shape: vt.Screen.CursorShape,
/// Whether the tab has the keyboard; a block cursor is an outline when not.
focused: bool,
/// The columns selected, a start and an end past the last.
selected: ?[2]usize,

/// The row's text, in runs of one color.
pub fn fstrs(self: *const RowDraw, arena: Allocator, params: rstd.rgl.drawlist.FStrParams) Allocator.Error!FStrList {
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
    if (self.focused and self.shape == .block) if (self.cursor) |c| if (c == i) return pair[1];
    return pair[0];
}

fn columnX(self: *const RowDraw, x0: f32, column: usize) f32 {
    return @floor(x0 + @as(f32, @floatFromInt(column)) * self.char_w);
}

pub fn draw(box: *core.Box, bucket: *Bucket, arena: Allocator, user_data: ?*anyopaque) rstd.rgl.font.cache.Error!void {
    const self: *const RowDraw = @ptrCast(@alignCast(user_data orelse return));
    const r = box.rect;
    const x0 = r.min.x + self.pad;
    var i: usize = 0;
    while (i < self.cells.len) {
        const bg = self.colors.pair(self.cells[i].style)[1];
        var j = i + 1;
        while (j < self.cells.len and self.colors.pair(self.cells[j].style)[1].equals(bg)) j += 1;
        if (!bg.equals(self.colors.bg)) {
            _ = try bucket.rect(arena, .{ .min = .{ .x = self.columnX(x0, i), .y = r.min.y }, .max = .{ .x = self.columnX(x0, j), .y = r.max.y } }, bg, 0, 0, 1);
        }
        i = j;
    }
    if (self.selected) |sel| {
        _ = try bucket.rect(arena, .{ .min = .{ .x = self.columnX(x0, sel[0]), .y = r.min.y }, .max = .{ .x = self.columnX(x0, sel[1]), .y = r.max.y } }, self.colors.selection, 0, 0, 1);
    }
    const c = self.cursor orelse return;
    const a = self.columnX(x0, c);
    const b = @floor(a + self.char_w);
    // a bar's and an underline's thickness, as a share of the cell
    const thin = @max(1, @round(self.char_w / 6));
    const rect: core.Bounds = switch (self.shape) {
        .block => .{ .min = .{ .x = a, .y = r.min.y }, .max = .{ .x = b, .y = r.max.y } },
        .underline => .{ .min = .{ .x = a, .y = r.max.y - thin }, .max = .{ .x = b, .y = r.max.y } },
        .bar => .{ .min = .{ .x = a, .y = r.min.y }, .max = .{ .x = a + thin, .y = r.max.y } },
    };
    // a block is an outline when the tab does not have the keyboard
    const border: f32 = if (self.shape == .block and !self.focused) 1 else 0;
    _ = try bucket.rect(arena, rect, self.colors.cursor, 0, border, 1);
}
