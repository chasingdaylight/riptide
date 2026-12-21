//! The few pieces of the reference's base layer the interface core uses:
//! axes, sides, ranges, and the rectangle arithmetic on rgl's `Bounds`.
//!
//! After `Axis2`, `Side`, `Rng1U64`, `FuzzyMatchRangeList`,
//! `contains_2f32`, `intersect_2f32`, `center_2f32` and `shift_2f32`
//! (`src/base/base_math.h`, `base_math.c`, `base_strings.h`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const rstd = @import("rstd");

pub const Bounds = rstd.rgl.rect.Bounds;
pub const PointF32 = rstd.rgl.geometry.PointF32;
pub const RGBAf32 = rstd.rgl.color.RGBAf32;

/// `Axis2`; the reference's invalid axis is `null` where one is optional.
pub const Axis2 = enum(u1) {
    x,
    y,

    /// `axis2_flip`
    pub fn flip(self: Axis2) Axis2 {
        return switch (self) {
            .x => .y,
            .y => .x,
        };
    }

    /// The axis's index, for shifting a per-axis flag (`FlagX << axis`).
    pub fn index(self: Axis2) u1 {
        return @backingInt(self);
    }
};

/// `Side`
pub const Side = enum { min, max };

/// `Rng1U64`
pub const RangeU64 = struct {
    min: u64 = 0,
    max: u64 = 0,

    /// Its ends in order (`r1u64`).
    pub fn of(a: u64, b: u64) RangeU64 {
        return .{ .min = @min(a, b), .max = @max(a, b) };
    }
};

/// `Rng1S64`
pub const RangeI64 = struct {
    min: i64 = 0,
    max: i64 = 0,
};

/// A fuzzy match's ranges of bytes in the string matched
/// (`FuzzyMatchRangeList`).
pub const FuzzyMatchRanges = []const RangeU64;

/// `p`'s component on `axis` (`v.v[axis]`).
pub fn get(p: PointF32, axis: Axis2) f32 {
    return switch (axis) {
        .x => p.x,
        .y => p.y,
    };
}

pub fn ptr(p: *PointF32, axis: Axis2) *f32 {
    return switch (axis) {
        .x => &p.x,
        .y => &p.y,
    };
}

/// The minimum inclusive, the maximum exclusive (`contains_2f32`).
pub fn contains(r: Bounds, p: PointF32) bool {
    return r.min.x <= p.x and p.x < r.max.x and r.min.y <= p.y and p.y < r.max.y;
}

/// `contains` of an optional rectangle; nothing is in none.
pub fn containsOpt(r: ?Bounds, p: PointF32) bool {
    return if (r) |b| contains(b, p) else false;
}

/// `intersect_2f32`
pub fn intersect(a: Bounds, b: Bounds) Bounds {
    return .{
        .min = .{ .x = @max(a.min.x, b.min.x), .y = @max(a.min.y, b.min.y) },
        .max = .{ .x = @min(a.max.x, b.max.x), .y = @min(a.max.y, b.max.y) },
    };
}

/// `center_2f32`
pub fn center(r: Bounds) PointF32 {
    return .{ .x = (r.min.x + r.max.x) / 2, .y = (r.min.y + r.max.y) / 2 };
}

/// `shift_2f32`
pub fn shift(r: Bounds, by: PointF32) Bounds {
    return .{ .min = r.min.add(by), .max = r.max.add(by) };
}

/// `r` from its corner and size.
pub fn fromPosSize(p: PointF32, size: PointF32) Bounds {
    return .{ .min = p, .max = p.add(size) };
}

/// The color's channels, for animating them one by one.
pub fn channels(c: RGBAf32) [4]f32 {
    return .{ c.r, c.g, c.b, c.a };
}

pub fn fromChannels(v: [4]f32) RGBAf32 {
    return .{ .r = v[0], .g = v[1], .b = v[2], .a = v[3] };
}

/// The reference's `char_is_space`: space, tab, the line breaks, form
/// feed and vertical tab.
pub fn isSpace(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\n' or c == '\r' or c == 0x0c or c == 0x0b;
}

/// The reference's `Clamp(a, x, b)`: `a` below it, then `b` above it,
/// without asserting `a <= b`.
pub fn clamp(a: f32, x: f32, b: f32) f32 {
    return if (x < a) a else if (x > b) b else x;
}
