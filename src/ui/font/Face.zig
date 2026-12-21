//! A font the cache opened: its bytes, its tables, its design metrics and,
//! once a hinted run asks for it, its hinter. rgl's `sfnt` reads the font
//! in place of the reference's font provider.
//!
//! After `FNT_FontHashNode`, `FP_Metrics`, `fp_font_open`,
//! `fp_font_open_from_static_data_string` and `fp_metrics_from_font`
//! (`src/font_cache/font_cache.h`, `src/font_provider/font_provider.h`,
//! `src/font_provider/dwrite/font_provider_dwrite.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");

const Allocator = std.mem.Allocator;
const font = rstd.rgl.font;
const Sfnt = font.sfnt.Sfnt;

const Face = @This();

data: []const u8,
/// Whether `data` is the cache's, read from a file, and freed with the face.
owns_data: bool,
/// Empty for a font from memory.
path: []const u8,
sfnt: Sfnt,
/// It points at `sfnt`, so a face never moves.
hinter: font.hint.Font,
/// The design metrics (`FP_Metrics`); the descent is positive.
units_per_em: f32,
ascent: f32,
descent: f32,
line_gap: f32,
capital_height: f32,

pub const Error = Allocator.Error || error{FontInvalid};

/// Parses `data`, which the face takes when `owns_data`, else borrows.
/// `path` is copied.
pub fn create(gpa: Allocator, data: []const u8, owns_data: bool, path: []const u8) Error!*Face {
    const sfnt = Sfnt.init(gpa, data, .{ .check = true }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.FontInvalid,
    };
    const head = sfnt.head orelse return error.FontInvalid;
    if (sfnt.cmap == null or sfnt.hmtx == null) return error.FontInvalid;
    if (sfnt.glyf == null and sfnt.cff == null) return error.FontInvalid;
    const upem = head.unitsPerEm();
    if (upem == 0) return error.FontInvalid;

    const v = sfnt.verticalMetrics();
    const ascent: f32 = @floatFromInt(v.ascender);
    const descent: f32 = @floatFromInt(-@as(i32, v.descender));
    const line_height: f32 = @floatFromInt(v.line_height);

    const self = try gpa.create(Face);
    errdefer gpa.destroy(self);
    self.* = .{
        .data = data,
        .owns_data = owns_data,
        .path = try gpa.dupe(u8, path),
        .sfnt = sfnt,
        .hinter = undefined,
        .units_per_em = @floatFromInt(upem),
        .ascent = ascent,
        .descent = descent,
        .line_gap = @max(line_height - ascent - descent, 0),
        .capital_height = capitalHeight(sfnt, ascent),
    };
    self.hinter = .init(gpa, &self.sfnt);
    return self;
}

pub fn destroy(self: *Face, gpa: Allocator) void {
    self.hinter.deinit();
    gpa.free(self.path);
    if (self.owns_data) gpa.free(self.data);
    gpa.destroy(self);
}

/// The metrics at `size` points (`fnt_metrics_from_tag_size`).
pub fn metrics(self: *const Face, size: f32) types.Metrics {
    const k = types.emPixels(size) / self.units_per_em;
    return .{
        .ascent = k * self.ascent,
        .descent = k * self.descent,
        .line_gap = k * self.line_gap,
        .capital_height = k * self.capital_height,
    };
}

/// OS/2's capital height, else the top of "H", else the ascent.
fn capitalHeight(sfnt: Sfnt, ascent: f32) f32 {
    if (sfnt.os2) |os2| {
        if (os2.version() >= 2 and os2.sCapHeight() > 0) return @floatFromInt(os2.sCapHeight());
    }
    const h = sfnt.getGlyphIndex('H') orelse return ascent;
    const box = sfnt.getGlyphBoundingBox(h) orelse return ascent;
    return @floatFromInt(box.y_max);
}
