//! One glyph rasterized to 8-bit coverage by rgl, hinted or not, with its
//! place relative to the pen and its advance in whole pixels. It takes the
//! place of the reference's font provider rasterizing one codepoint.
//!
//! After `fp_raster` (`src/font_provider/dwrite/font_provider_dwrite.c`),
//! commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games
//! Tools.

const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");
const Face = @import("Face.zig");

const Allocator = std.mem.Allocator;
const render = rstd.rgl.font.render;
const GlyphIndex = rstd.rgl.font.sfnt.types.GlyphIndex;

pub const Error = Allocator.Error || error{GlyphInvalid};

pub const Bitmap = struct {
    /// Zero for a glyph that draws nothing.
    width: u32,
    height: u32,
    /// From the pen on the baseline to the bitmap's top left.
    off_x: i32,
    off_y: i32,
    advance: f32,
};

/// `codepoint`'s glyph, or the font's missing glyph when it has none or it
/// is null (bytes that are not UTF-8), at an em of `em_px` pixels; its
/// coverage replaces `pixels`' contents. A glyph the hinter fails on is
/// drawn unhinted.
pub fn glyph(gpa: Allocator, face: *Face, codepoint: ?u21, em_px: f32, flags: types.RasterFlags, pixels: *std.ArrayList(u8)) Error!Bitmap {
    pixels.clearRetainingCapacity();
    const gid: GlyphIndex = if (codepoint) |cp| face.sfnt.getGlyphIndex(cp) orelse .notdef else .notdef;
    if (flags.hinted) hinted: {
        const ppem: u16 = @intFromFloat(std.math.clamp(@round(em_px), 1, std.math.maxInt(u16)));
        const opts: rstd.rgl.font.hint.Font.Options = .{ .target = if (flags.smooth) .light else .normal };
        const r = render.rasterize.glyphBitmapHinted(&face.hinter, gpa, pixels, @backingInt(gid), ppem, opts) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {
                pixels.clearRetainingCapacity();
                break :hinted;
            },
        };
        return .{
            .width = r.bitmap.width,
            .height = r.bitmap.height,
            .off_x = r.bitmap.off_x,
            .off_y = r.bitmap.off_y,
            .advance = @round(@as(f32, @floatFromInt(r.advance)) / 64),
        };
    }
    const scale = em_px / face.units_per_em;
    const bmp = render.rasterize.glyphBitmap(face.sfnt, gpa, pixels, gid, scale, scale) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.GlyphInvalid,
    };
    const advance: f32 = @floatFromInt(face.sfnt.getGlyphMetrics(gid).advance_width);
    return .{
        .width = bmp.width,
        .height = bmp.height,
        .off_x = bmp.off_x,
        .off_y = bmp.off_y,
        .advance = @round(advance * scale),
    };
}
