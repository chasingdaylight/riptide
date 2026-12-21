//! The few pieces of the reference's base layer the interface core uses:
//! axes, sides and ranges; its rectangle arithmetic is rgl's `Bounds`.
//!
//! After `Axis2`, `Side`, `Rng1U64` and `FuzzyMatchRangeList`
//! (`src/base/base_math.h`, `base_strings.h`), commit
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
pub const Side = enum {
    min,
    max,

    /// `side_flip`
    pub fn flip(self: Side) Side {
        return switch (self) {
            .min => .max,
            .max => .min,
        };
    }
};

/// `Dir2`; the reference's invalid direction is `null` where one is optional.
pub const Dir2 = enum {
    left,
    up,
    right,
    down,

    /// `axis2_from_dir2`
    pub fn axis(self: Dir2) Axis2 {
        return switch (self) {
            .left, .right => .x,
            .up, .down => .y,
        };
    }

    /// `side_from_dir2`
    pub fn side(self: Dir2) Side {
        return switch (self) {
            .left, .up => .min,
            .right, .down => .max,
        };
    }
};

/// `Rng1U64`
pub const RangeU64 = rstd.rgl.drawlist.RangeU64;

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

/// `contains` of an optional rectangle; nothing is in none.
pub fn containsOpt(r: ?Bounds, p: PointF32) bool {
    return if (r) |b| b.contains(p) else false;
}

/// The reference's `Clamp(a, x, b)` (and `clamp_1s64`): `a` below it, then
/// `b` above it, without asserting `a <= b`.
pub fn clamp(a: anytype, x: anytype, b: anytype) @TypeOf(a, x, b) {
    const T = @TypeOf(a, x, b);
    const lo: T = a;
    const hi: T = b;
    return if (x < lo) lo else if (x > hi) hi else x;
}
