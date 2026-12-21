//! Hue, saturation and value to red, green and blue, which rgl's colors
//! lack (they have HSL); a general helper meant for rstd's `rgl.color`.
//!
//! After `rgb_from_hsv` (`src/base/base_math.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const core = @import("../core/__root__.zig");

/// Gamma-encoded RGB, each of `h`, `s` and `v` from 0 to 1, with alpha `a`
/// (`rgb_from_hsv`).
pub fn rgbaFromHsva(h: f32, s: f32, v: f32, a: f32) core.RGBAf32 {
    const deg = @rem(h * 360, 360);
    const c = v * s;
    const x = c * (1 - @abs(@rem(deg / 60, 2) - 1));
    const m = v - c;
    // the reference's ranges, a negative hue included
    const rgb: [3]f32 = if ((deg >= 0 and deg < 60) or (deg >= 360 and deg < 420))
        .{ c, x, 0 }
    else if (deg >= 60 and deg < 120)
        .{ x, c, 0 }
    else if (deg >= 120 and deg < 180)
        .{ 0, c, x }
    else if (deg >= 180 and deg < 240)
        .{ 0, x, c }
    else if (deg >= 240 and deg < 300)
        .{ x, 0, c }
    else if ((deg >= 300 and deg <= 360) or (deg >= -60 and deg <= 0))
        .{ c, 0, x }
    else
        .{ 0, 0, 0 };
    return .{ .r = rgb[0] + m, .g = rgb[1] + m, .b = rgb[2] + m, .a = a };
}
