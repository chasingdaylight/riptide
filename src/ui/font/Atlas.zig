//! A glyph atlas: a texture of a fixed size, so that a piece's texture and
//! part of it stay valid, and the space left in it. rgl's guillotine packer
//! (`rgl.pack`) places the glyphs in place of the reference's quadtree.
//!
//! After `FNT_Atlas` and `fnt_atlas_region_alloc`
//! (`src/font_cache/font_cache.h`, `font_cache.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const rstd = @import("rstd");

const Allocator = std.mem.Allocator;
const rgl = rstd.rgl;
const RGBA = rgl.color.RGBA;

const Atlas = @This();

/// sRGB-encoded white, the coverage in alpha.
image: rgl.RgbaImage,
packer: rgl.pack.Context,

/// The reference's atlas size, in pixels each way.
pub const size = 1024;
/// The reference's atlases at most.
pub const max_count = 64;
/// Free pixels right of and below each glyph (the reference's 2).
pub const padding = 2;

/// Transparent white, so that a filter blending a glyph's edge with its
/// neighbors does not darken it.
const clear: RGBA = .{ .r = 255, .g = 255, .b = 255, .a = 0 };

pub fn create(gpa: Allocator) Allocator.Error!*Atlas {
    const self = try gpa.create(Atlas);
    errdefer gpa.destroy(self);
    var image: rgl.RgbaImage = try .init(gpa, size, size, clear);
    errdefer image.deinit(gpa);
    self.* = .{ .image = image, .packer = try .init(gpa, size, size, .{}) };
    return self;
}

pub fn destroy(self: *Atlas, gpa: Allocator) void {
    self.image.deinit(gpa);
    self.packer.deinit();
    gpa.destroy(self);
}

/// The top left of room for a `w` by `h` bitmap, or null when there is none.
pub fn alloc(self: *Atlas, w: u32, h: u32) Allocator.Error!?[2]u32 {
    var rects = [_]rgl.pack.Rect{.{ .w = w + padding, .h = h + padding }};
    rgl.pack.pack(rgl.pack.Rect, &self.packer, &rects, .{}) catch |err| switch (err) {
        error.NoSpaceLeft => return null,
        error.OutOfMemory => return error.OutOfMemory,
    };
    return .{ @intCast(rects[0].x), @intCast(rects[0].y) };
}

/// Writes `coverage` (`w` wide, rows top to bottom) at (`x`, `y`).
pub fn fill(self: *Atlas, x: u32, y: u32, w: u32, coverage: []const u8) void {
    for (coverage, 0..) |a, i| {
        const px: u32 = @intCast(i % w);
        const py: u32 = @intCast(i / w);
        self.image.setPixel(x + px, y + py, .{ .r = 255, .g = 255, .b = 255, .a = a });
    }
}
