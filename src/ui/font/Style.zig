//! What the cache keeps for one font at one size with one set of raster
//! flags: its metrics in pixels, each codepoint's glyph as placed in an
//! atlas, and this frame's runs.
//!
//! After `FNT_Hash2StyleRasterCacheNode`, `FNT_RasterCacheInfo` and
//! `FNT_RunCacheNode` (`src/font_cache/font_cache.h`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");

const Allocator = std.mem.Allocator;
const rgl = rstd.rgl;

const Style = @This();

pub const Key = struct {
    tag: types.Tag,
    /// The size's bits, as the reference hashes the size itself.
    size_bits: u32,
    flags: types.RasterFlags,
};

/// A codepoint's glyph (`FNT_RasterCacheInfo`).
pub const Glyph = struct {
    /// Null when the glyph draws nothing or found no room.
    texture: ?*const rgl.RgbaImage = null,
    subrect: rgl.rect.Bounds = .{},
    offset: rgl.geometry.PointF32 = .zero,
    advance: f32 = 0,
    /// The line's height when the glyph draws something, else 0 (the
    /// reference's raster height).
    height: f32 = 0,
};

/// The key of bytes that are not UTF-8, which draw the missing glyph.
pub const invalid_key: u32 = std.math.maxInt(u32);

em_px: f32,
metrics: types.Metrics,
flags: types.RasterFlags,
/// Codepoints, or `invalid_key`, to their glyphs.
glyphs: std.AutoHashMapUnmanaged(u32, Glyph) = .empty,
/// In the cache's frame arena, valid while `run_frame` is the cache's frame.
runs: std.StringHashMapUnmanaged(types.Run) = .empty,
run_frame: u64 = 0,

pub fn create(gpa: Allocator, em_px: f32, metrics: types.Metrics, flags: types.RasterFlags) Allocator.Error!*Style {
    const self = try gpa.create(Style);
    self.* = .{ .em_px = em_px, .metrics = metrics, .flags = flags };
    return self;
}

pub fn destroy(self: *Style, gpa: Allocator) void {
    self.glyphs.deinit(gpa);
    gpa.destroy(self);
}

/// The height a visible glyph gives a run: the line's, rounded, plus one
/// pixel, as the reference's provider sizes its raster.
pub fn lineRasterHeight(self: *const Style) f32 {
    return @round(self.metrics.lineHeight()) + 1;
}
