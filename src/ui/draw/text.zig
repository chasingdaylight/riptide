//! Text drawn as rectangles: each piece of a run is its glyph's part of an
//! atlas, placed from the pen on the baseline and tinted by the color.
//!
//! After `dr_truncated_fancy_run_list`, `dr_text_run` and `dr_text`
//! (`src/draw/draw.h`, `draw.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const rstd = @import("rstd");
const font = @import("../font/__root__.zig");
const fancy = @import("fancy.zig");
const Bucket = @import("Bucket.zig");

const Allocator = std.mem.Allocator;
const Bounds = rstd.rgl.rect.Bounds;
const PointF32 = rstd.rgl.geometry.PointF32;
const RGBAf32 = rstd.rgl.color.RGBAf32;

/// `run`'s pieces from `p`, a point on the baseline (`dr_text_run`).
pub fn textRun(self: *Bucket, arena: Allocator, p: PointF32, color: RGBAf32, run: font.Run) Allocator.Error!void {
    var advance: f32 = 0;
    for (run.pieces) |piece| {
        try drawPiece(self, arena, p, advance, piece, color);
        advance += piece.advance;
    }
}

/// `string` laid out by `cache` and drawn from `p` on the baseline
/// (`dr_text`). Panics on a tag `cache` did not make.
pub fn text(self: *Bucket, arena: Allocator, cache: *font.Cache, tag: font.Tag, size: f32, base_align_px: f32, tab_size_px: f32, flags: font.RasterFlags, p: PointF32, color: RGBAf32, string: []const u8) font.Error!void {
    const run = try cache.runFromString(tag, size, base_align_px, tab_size_px, flags, string);
    try textRun(self, arena, p, color, run);
}

/// The runs of `list` from `p`, with their underlines and strikethroughs,
/// up to `max_x` pixels; when they are wider, cut short before
/// `trailer_run` (an ellipsis), drawn fading in the last run's color
/// (`dr_truncated_fancy_run_list`).
pub fn truncatedFancyRunList(self: *Bucket, arena: Allocator, p: PointF32, list: *const fancy.FRunList, max_x: f32, trailer_run: font.Run) Allocator.Error!void {
    const trailer_enabled = list.dim.x > max_x and trailer_run.dim.x < max_x;
    var advance: f32 = 0;
    var trailer_found = false;
    var last_color: RGBAf32 = .{ .r = 0, .g = 0, .b = 0, .a = 0 };
    runs: for (list.items.items) |fr| {
        var range_min: f32 = 100000;
        var range_max: f32 = 0;
        const pre_advance = advance;
        last_color = fr.color;
        for (fr.run.pieces) |piece| {
            if (trailer_enabled and advance + piece.advance > max_x - trailer_run.dim.x) {
                trailer_found = true;
                break;
            }
            if (!trailer_enabled and advance + piece.advance > max_x) break :runs;
            try drawPiece(self, arena, p, advance, piece, fr.color);
            advance += piece.advance;
            range_min = @min(pre_advance, range_min);
            range_max = @max(advance, range_max);
        }
        const descent = fr.run.descent;
        const ascent = fr.run.ascent;
        // the reference also underlines a run with no piece drawn, from 100000 back to 0
        if (fr.underline_thickness > 0 and range_min < range_max) {
            const y = p.y + descent + descent / 8;
            _ = try self.rect(arena, box(p.x + range_min, y, p.x + range_max, y + fr.underline_thickness), fr.color, 0, 0, 0.8);
        }
        if (fr.strikethrough_thickness > 0) {
            const y = p.y + descent - ascent / 2;
            _ = try self.rect(arena, box(p.x + pre_advance, y, p.x + advance, y + fr.strikethrough_thickness), fr.color, 0, 0, 1);
        }
        if (trailer_found) break;
    }

    if (trailer_found) {
        var color = last_color;
        for (trailer_run.pieces) |piece| {
            if (piece.texture != null) {
                try drawPiece(self, arena, p, advance, piece, color);
                color.a *= 0.5;
            }
            advance += piece.advance;
        }
    }
}

/// One piece at `advance` past `p`; nothing for a piece without a texture.
fn drawPiece(self: *Bucket, arena: Allocator, p: PointF32, advance: f32, piece: font.Piece, color: RGBAf32) Allocator.Error!void {
    const texture = piece.texture orelse return;
    const size = piece.subrect.size();
    if (size.x == 0 or size.y == 0) return;
    const x = p.x + piece.offset.x + advance;
    const y = p.y + piece.offset.y;
    _ = try self.img(arena, box(x, y, x + size.x, y + size.y), piece.subrect, texture, color, 0, 0, 0);
}

fn box(x0: f32, y0: f32, x1: f32, y1: f32) Bounds {
    return .{ .min = .{ .x = x0, .y = y0 }, .max = .{ .x = x1, .y = y1 } };
}
