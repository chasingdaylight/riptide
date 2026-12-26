//! A row of a terminal's cells as the Terminal view draws it: its text in
//! pieces, each in runs of one color, and under it the cells' backgrounds,
//! the selection and the cursor in its shape. A wide character, one with
//! combining marks, or one the code font lacks (drawn with a fallback
//! font's glyph) is a piece of its own, in its cells, so that the cells
//! after it stay in their columns whatever its glyphs' advances; a glyph
//! wider than its cells is drawn smaller (#567), an emoji of several
//! characters is one glyph where a font has it, and other marks are drawn
//! over their character (`Marks`). Box drawing, block and powerline
//! characters are blanks in the text and drawn to fill their cells, whatever
//! the font (`rgl.font.cells`, #857). A link the program wrote is underlined.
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
const FStrParams = rstd.rgl.drawlist.FStrParams;
const fnt = rstd.rgl.font.cache;
const drawn_cells = rstd.rgl.font.cells;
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

    /// The colors the program's questions about them are answered with.
    pub fn forScreen(self: *const Colors) vt.Screen.Colors {
        var basic: [16][3]u8 = undefined;
        for (&basic, self.basic) |*o, c| o.* = srgb8(c);
        return .{ .fg = srgb8(self.fg), .bg = srgb8(self.bg), .cursor = srgb8(self.cursor), .basic = basic };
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

/// `c` in sRGB's eight bits a channel, as `linear` reads them.
fn srgb8(c: RGBA) [3]u8 {
    const law = rstd.rgl.color.SrgbStd.gamma_law;
    var out: [3]u8 = undefined;
    for (&out, [3]f32{ c.r, c.g, c.b }) |*o, v| o.* = @intFromFloat(@round(std.math.clamp(rstd.rgl.color.gammaEncodeChannel(law, v), 0, 1) * 255));
    return out;
}

cells: []const vt.Cell,
cache: *fnt.Cache,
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

/// Cells of the row drawn as one text box, in runs of one color.
pub const Piece = struct {
    /// Its cells: a run of characters of one cell and no marks, or one
    /// character of one or two cells.
    cells: usize,
    fstrs: FStrList,
    /// The marks that draw of a character drawn alone, in UTF-8, and their color.
    marks: []const u8 = "",
    mark_color: RGBA = .{ .r = 0, .g = 0, .b = 0, .a = 0 },
};

/// What draws a piece's marks over its character, as a custom draw of the
/// piece's box: a mark with a cell's advance on the cell, one with none
/// from the cell's end, as fonts draw each kind; over a wide character,
/// half a cell further.
pub const Marks = struct {
    cache: *fnt.Cache,
    params: FStrParams,
    char_w: f32,
    piece: *const Piece,

    pub fn draw(box: *core.Box, bucket: *Bucket, arena: Allocator, user_data: ?*anyopaque) fnt.Error!void {
        const self: *const Marks = @ptrCast(@alignCast(user_data orelse return));
        const p = box.textPosition(self.cache);
        const span: f32 = @floatFromInt(self.piece.cells);
        var it = std.unicode.Utf8View.initUnchecked(self.piece.marks).iterator();
        while (it.nextCodepointSlice()) |m| {
            const run = try self.cache.runFromString(self.params.font, self.params.size, 0, 0, self.params.raster_flags, m);
            const x = p.x + (span - 1) * self.char_w / 2 + self.char_w - run.dim.x;
            try bucket.textRun(arena, .{ .x = @floor(x), .y = p.y }, self.piece.mark_color, run);
        }
    }
};

/// The row's text, in pieces from its first cell to its last; the glyphs
/// `params`' font has are looked up in `cache`, all taken as there without.
pub fn pieces(self: *const RowDraw, arena: Allocator, cache: ?*const fnt.Cache, params: FStrParams) Allocator.Error![]Piece {
    var out: std.ArrayList(Piece) = .empty;
    var i: usize = 0;
    while (i < self.cells.len) {
        var end = i + 1;
        if (alone(self.cells[i], cache, params.font)) {
            if (self.cells[i].part == .left and end < self.cells.len) end += 1;
        } else {
            while (end < self.cells.len and !alone(self.cells[end], cache, params.font)) end += 1;
        }
        const by_itself = alone(self.cells[i], cache, params.font);
        if (by_itself) if (try emojiOf(arena, self.cells[i])) |text| {
            var piece: Piece = .{ .cells = end - i, .fstrs = .empty };
            try piece.fstrs.pushNew(arena, self.fitted(params, piece.cells), .{ .color = self.fgAt(i) }, text);
            try out.append(arena, piece);
            i = end;
            continue;
        };
        var piece: Piece = .{ .cells = end - i, .fstrs = try self.fstrsOf(arena, if (by_itself) self.fitted(params, end - i) else params, i, end) };
        if (by_itself) {
            var marks: std.ArrayList(u8) = .empty;
            // marks of no width that draw; the rest would need the font to shape them
            for (self.cells[i].joined()) |m| {
                const p = vt.width.props(m);
                if (p.width == 0 and !p.ignorable) try appendChar(arena, &marks, m);
            }
            piece.marks = marks.items;
            piece.mark_color = self.fgAt(i);
        }
        try out.append(arena, piece);
        i = end;
    }
    return out.items;
}

/// The characters of `c` when together they are one emoji; null for any other.
fn emojiOf(arena: Allocator, c: vt.Cell) Allocator.Error!?[]const u8 {
    if (c.joined().len == 0) return null;
    var text: std.ArrayList(u8) = .empty;
    try appendChar(arena, &text, c.char);
    for (c.joined()) |m| try appendChar(arena, &text, m);
    const seq = rstd.rgl.font.shape.emoji.sequence(text.items) orelse return null;
    return if (seq.len == text.items.len) text.items else null;
}

/// `params` with glyphs no wider than `cells` cells.
fn fitted(self: *const RowDraw, params: FStrParams, cells: usize) FStrParams {
    var out = params;
    out.raster_flags.max_advance = @intFromFloat(@max(1, @floor(@as(f32, @floatFromInt(cells)) * self.char_w)));
    return out;
}

/// A wide character, one with marks, or one `font` lacks is drawn alone.
fn alone(c: vt.Cell, cache: ?*const fnt.Cache, font: fnt.Tag) bool {
    if (c.part == .left or c.joined().len > 0) return true;
    // the code fonts have ASCII; a right half draws nothing, nor does what fills its cell
    if (c.char < 0x80 or c.part == .right or drawn_cells.has(c.char)) return false;
    const from = cache orelse return false;
    return !from.hasGlyph(font, c.char);
}

/// The text of cells `from` to `to` in runs of one color, without marks;
/// the right halves of wide characters hold nothing, and a control or
/// default ignorable character is drawn as a blank.
fn fstrsOf(self: *const RowDraw, arena: Allocator, params: FStrParams, from: usize, to: usize) Allocator.Error!FStrList {
    var out: FStrList = .empty;
    var i = from;
    while (i < to) {
        const color = self.fgAt(i);
        var bytes: std.ArrayList(u8) = .empty;
        var j = i;
        while (j < to and self.fgAt(j).equals(color)) : (j += 1) {
            const c = self.cells[j];
            if (c.part == .right) continue;
            const base: u21 = if (c.char < 0x20 or drawn_cells.has(c.char) or (c.char >= 0x80 and vt.width.props(c.char).ignorable)) ' ' else c.char;
            try appendChar(arena, &bytes, base);
        }
        try out.pushNew(arena, params, .{ .color = color }, bytes.items);
        i = j;
    }
    return out;
}

fn appendChar(arena: Allocator, bytes: *std.ArrayList(u8), c: u21) Allocator.Error!void {
    var buf: [4]u8 = undefined;
    const n = std.unicode.utf8Encode(c, &buf) catch blk: {
        buf[0] = '?';
        break :blk 1;
    };
    try bytes.appendSlice(arena, buf[0..n]);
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

pub fn draw(box: *core.Box, bucket: *Bucket, arena: Allocator, user_data: ?*anyopaque) fnt.Error!void {
    const self: *const RowDraw = @ptrCast(@alignCast(user_data orelse return));
    // whole pixels and hard edges, so that cells of one color meet
    const r: core.Bounds = .{ .min = .{ .x = box.rect.min.x, .y = @round(box.rect.min.y) }, .max = .{ .x = box.rect.max.x, .y = @round(box.rect.max.y) } };
    const x0 = r.min.x + self.pad;
    var i: usize = 0;
    while (i < self.cells.len) {
        const bg = self.colors.pair(self.cells[i].style)[1];
        var j = i + 1;
        while (j < self.cells.len and self.colors.pair(self.cells[j].style)[1].equals(bg)) j += 1;
        if (!bg.equals(self.colors.bg)) {
            _ = try bucket.rect(arena, .{ .min = .{ .x = self.columnX(x0, i), .y = r.min.y }, .max = .{ .x = self.columnX(x0, j), .y = r.max.y } }, bg, 0, 0, 0);
        }
        i = j;
    }
    // a link the program wrote, underlined
    i = 0;
    while (i < self.cells.len) {
        if (!self.cells[i].link) {
            i += 1;
            continue;
        }
        var j = i + 1;
        while (j < self.cells.len and self.cells[j].link) j += 1;
        _ = try bucket.rect(arena, .{ .min = .{ .x = self.columnX(x0, i), .y = r.max.y - 1 }, .max = .{ .x = self.columnX(x0, j), .y = r.max.y } }, self.fgAt(i), 0, 0, 1);
        i = j;
    }
    if (self.selected) |sel| {
        _ = try bucket.rect(arena, .{ .min = .{ .x = self.columnX(x0, sel[0]), .y = r.min.y }, .max = .{ .x = self.columnX(x0, sel[1]), .y = r.max.y } }, self.colors.selection, 0, 0, 0);
    }
    try self.drawCursor(bucket, arena, r, x0);
    // under the text, whose blanks these are
    for (self.cells, 0..) |cell, column| {
        if (!drawn_cells.has(cell.char)) continue;
        const at: core.Bounds = .{ .min = .{ .x = self.columnX(x0, column), .y = r.min.y }, .max = .{ .x = self.columnX(x0, column + 1), .y = r.max.y } };
        _ = try bucket.cellGlyph(arena, self.cache, cell.char, at, self.fgAt(column));
    }
}

fn drawCursor(self: *const RowDraw, bucket: *Bucket, arena: Allocator, r: core.Bounds, x0: f32) Allocator.Error!void {
    const c = self.cursor orelse return;
    const a = self.columnX(x0, c);
    // on a wide character, two cells wide
    const span: f32 = if (c < self.cells.len and self.cells[c].part == .left) 2 else 1;
    const b = @floor(a + self.char_w * span);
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
