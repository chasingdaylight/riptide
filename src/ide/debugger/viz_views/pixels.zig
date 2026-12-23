//! A bitmap's pixels: its formats, each pixel's color, and the image of a
//! debuggee's bytes. After `R_Tex2DFormat` (`src/render/render_core.mdesk`)
//! and `RD_VIEW_UI_FUNCTION_DEF(bitmap)` (`src/raddbg/raddbg_views.c`: the
//! hovered pixel's color), commit d33d0a49 of EpicGames/raddebugger; MIT,
//! Copyright (c) Epic Games Tools. The reference uploads the bytes as a
//! texture of the format; here each pixel is made RGBA.

const std = @import("std");
const rgl = @import("rstd").rgl;

const Allocator = std.mem.Allocator;
const RGBAf32 = rgl.color.RGBAf32;
const RgbaImage = rgl.RgbaImage;

/// `R_Tex2DFormat`, but for `null`.
pub const Format = enum {
    r8,
    rg8,
    rgba8,
    bgra8,
    r16,
    rgba16,
    r32,
    rg32,
    rgba32,

    /// `r_tex2d_format_bytes_per_pixel_table`.
    pub fn bytesPerPixel(f: Format) u64 {
        return switch (f) {
            .r8 => 1,
            .rg8, .r16 => 2,
            .rgba8, .bgra8, .r32 => 4,
            .rgba16, .rg32 => 8,
            .rgba32 => 16,
        };
    }

    /// The format named `name`, whatever its case; RGBA8 for any other.
    pub fn fromName(name: []const u8) Format {
        for (std.enums.values(Format)) |f| if (std.ascii.eqlIgnoreCase(name, @tagName(f))) return f;
        return .rgba8;
    }
};

fn unorm8(b: u8) f32 {
    return @as(f32, @floatFromInt(b)) / 255;
}

fn unorm16(p: []const u8, i: usize) f32 {
    return @as(f32, @floatFromInt(std.mem.readInt(u16, p[i * 2 ..][0..2], .little))) / 65535;
}

fn float32(p: []const u8, i: usize) f32 {
    return @bitCast(std.mem.readInt(u32, p[i * 4 ..][0..4], .little));
}

/// The color of the pixel `p`, `f.bytesPerPixel()` bytes.
pub fn colorOf(f: Format, p: []const u8) RGBAf32 {
    return switch (f) {
        .r8 => .{ .r = unorm8(p[0]), .g = 0, .b = 0, .a = 1 },
        .rg8 => .{ .r = unorm8(p[0]), .g = unorm8(p[1]), .b = 0, .a = 1 },
        .rgba8 => .{ .r = unorm8(p[0]), .g = unorm8(p[1]), .b = unorm8(p[2]), .a = unorm8(p[3]) },
        .bgra8 => .{ .r = unorm8(p[2]), .g = unorm8(p[1]), .b = unorm8(p[0]), .a = unorm8(p[3]) },
        .r16 => .{ .r = unorm16(p, 0), .g = 0, .b = 0, .a = 1 },
        .rgba16 => .{ .r = unorm16(p, 0), .g = unorm16(p, 1), .b = unorm16(p, 2), .a = unorm16(p, 3) },
        .r32 => .{ .r = float32(p, 0), .g = 0, .b = 0, .a = 1 },
        .rg32 => .{ .r = float32(p, 0), .g = float32(p, 1), .b = 0, .a = 1 },
        .rgba32 => .{ .r = float32(p, 0), .g = float32(p, 1), .b = float32(p, 2), .a = float32(p, 3) },
    };
}

fn byteOf(v: f32) u8 {
    return std.math.lossyCast(u8, @round(std.math.clamp(v, 0, 1) * 255));
}

/// The `w` by `h` image of `data`, rows of pixels of format `f` without
/// padding, in `a`; null where `data` is short of it.
pub fn imageOf(a: Allocator, f: Format, w: u32, h: u32, data: []const u8) Allocator.Error!?RgbaImage {
    const bpp = f.bytesPerPixel();
    if (w == 0 or h == 0 or data.len < @as(u64, w) * h * bpp) return null;
    const img = try RgbaImage.init(a, w, h, null);
    for (img.data, 0..) |*px, i| {
        const c = colorOf(f, data[i * bpp ..][0..bpp]);
        px.* = .{ .r = byteOf(c.r), .g = byteOf(c.g), .b = byteOf(c.b), .a = byteOf(c.a) };
    }
    return img;
}
