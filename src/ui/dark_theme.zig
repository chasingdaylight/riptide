//! The RAD Debugger's default dark theme: its colors by tags, sRGB as the
//! reference writes them, made linear as it does (`linear_from_srgba` of
//! `rgba_from_u32`).
//!
//! From the "Default (Dark)" entry of `RD_ThemePresetTable`
//! (`src/raddbg/raddbg.mdesk`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools. Copied by hand; edit it only to
//! follow that table.

const rgl = @import("rstd").rgl;
const core = @import("core/__root__.zig");

const srgb = rgl.color.SrgbStd.gamma_law;

const Entry = struct { tags: []const []const u8, rgba: u32 };

const table = [_]Entry{
    .{ .tags = &.{"background"}, .rgba = 0x1f1f1fff },
    .{ .tags = &.{ "alt", "background" }, .rgba = 0x222222ff },
    .{ .tags = &.{ "pop", "background" }, .rgba = 0x675331ff },
    .{ .tags = &.{ "fresh", "background" }, .rgba = 0x3d3631ff },
    .{ .tags = &.{ "match", "background" }, .rgba = 0x31393dff },
    .{ .tags = &.{"border"}, .rgba = 0x404040ff },
    .{ .tags = &.{"text"}, .rgba = 0xe5e5e5ff },
    .{ .tags = &.{ "weak", "text" }, .rgba = 0xa4a4a4ff },
    .{ .tags = &.{ "good", "text" }, .rgba = 0x32a852ff },
    .{ .tags = &.{ "neutral", "text" }, .rgba = 0x3a90bbff },
    .{ .tags = &.{ "bad", "text" }, .rgba = 0xcf5242ff },
    .{ .tags = &.{"hover"}, .rgba = 0xffffffff },
    .{ .tags = &.{ "focus", "overlay" }, .rgba = 0x2292eb14 },
    .{ .tags = &.{ "focus", "border" }, .rgba = 0x2392ebff },
    .{ .tags = &.{"cursor"}, .rgba = 0x8aff00ff },
    .{ .tags = &.{"selection"}, .rgba = 0x99ccff0f },
    .{ .tags = &.{ "inactive", "background" }, .rgba = 0x16 },
    .{ .tags = &.{"drop_shadow"}, .rgba = 0x0000007f },
    .{ .tags = &.{ "good_pop", "background" }, .rgba = 0x2c5b36ff },
    .{ .tags = &.{ "good_pop", "border" }, .rgba = 0x568761ff },
    .{ .tags = &.{ "good_pop", "hover" }, .rgba = 0xe3f5d3ff },
    .{ .tags = &.{ "good_pop", "weak", "text" }, .rgba = 0xe3f5d3ff },
    .{ .tags = &.{ "bad_pop", "background" }, .rgba = 0x803425ff },
    .{ .tags = &.{ "bad_pop", "hover" }, .rgba = 0xff825cff },
    .{ .tags = &.{"code_default"}, .rgba = 0xecececff },
    .{ .tags = &.{"code_symbol"}, .rgba = 0xceaf64ff },
    .{ .tags = &.{"code_type"}, .rgba = 0xceaf64ff },
    .{ .tags = &.{"code_local"}, .rgba = 0xa7dae8ff },
    .{ .tags = &.{"code_register"}, .rgba = 0xb7afd5ff },
    .{ .tags = &.{"code_keyword"}, .rgba = 0x838b8fff },
    .{ .tags = &.{"code_delimiter_or_operator"}, .rgba = 0x838b8fff },
    .{ .tags = &.{"code_numeric"}, .rgba = 0x9cb198ff },
    .{ .tags = &.{"code_numeric_alt_digit_group"}, .rgba = 0x6d8e67ff },
    .{ .tags = &.{"code_string"}, .rgba = 0x9cb198ff },
    .{ .tags = &.{"code_meta"}, .rgba = 0xb9819aff },
    .{ .tags = &.{"code_comment"}, .rgba = 0x627b5eff },
    .{ .tags = &.{"line_info_0"}, .rgba = 0x3c2d25ff },
    .{ .tags = &.{"line_info_1"}, .rgba = 0x3c3925ff },
    .{ .tags = &.{"line_info_2"}, .rgba = 0x2e4837ff },
    .{ .tags = &.{"line_info_3"}, .rgba = 0x2e3d48ff },
    .{ .tags = &.{"line_info_4"}, .rgba = 0x3c2d25ff },
    .{ .tags = &.{"line_info_5"}, .rgba = 0x3c3925ff },
    .{ .tags = &.{"line_info_6"}, .rgba = 0x2e4837ff },
    .{ .tags = &.{"line_info_7"}, .rgba = 0x2e3d48ff },
    .{ .tags = &.{"thread_0"}, .rgba = 0xebb624ff },
    .{ .tags = &.{"thread_1"}, .rgba = 0x26d0d2ff },
    .{ .tags = &.{"thread_unwound"}, .rgba = 0xb2ccd8ff },
    .{ .tags = &.{"thread_error"}, .rgba = 0xb23219ff },
    .{ .tags = &.{"breakpoint"}, .rgba = 0xa72911ff },
    .{ .tags = &.{ "floating", "background" }, .rgba = 0x1b1b1baf },
    .{ .tags = &.{ "floating", "background", "alt" }, .rgba = 0x0000005f },
    .{ .tags = &.{ "floating", "background", "fresh" }, .rgba = 0x31393d5f },
    .{ .tags = &.{ "floating", "border" }, .rgba = 0xbfbfbf1f },
    .{ .tags = &.{ "floating", "scroll_bar", "background" }, .rgba = 0x3b3b3b5f },
    .{ .tags = &.{ "floating", "scroll_bar", "border" }, .rgba = 0x5f5f5f5f },
    .{ .tags = &.{ "scroll_bar", "background" }, .rgba = 0x2b2b2bff },
    .{ .tags = &.{ "scroll_bar", "border" }, .rgba = 0x3f3f3fff },
    .{ .tags = &.{ "implicit", "background" }, .rgba = 0x00000000 },
    .{ .tags = &.{ "implicit", "border" }, .rgba = 0x00000000 },
    .{ .tags = &.{ "hollow", "background" }, .rgba = 0x00000000 },
    .{ .tags = &.{ "hollow", "border" }, .rgba = 0xffffff1f },
    .{ .tags = &.{ "tab", "background" }, .rgba = 0x333333ff },
    .{ .tags = &.{ "tab", "border" }, .rgba = 0x2392ebff },
    .{ .tags = &.{ "tab", "inactive", "background" }, .rgba = 0 },
    .{ .tags = &.{ "tab", "inactive", "border" }, .rgba = 0x42494eff },
    .{ .tags = &.{ "tab", "auto", "background" }, .rgba = 0x3e4d6eff },
    .{ .tags = &.{ "tab", "auto", "inactive", "background" }, .rgba = 0x3e4d6e39 },
    .{ .tags = &.{ "drop_site", "background" }, .rgba = 0xffffff05 },
    .{ .tags = &.{ "drop_site", "border" }, .rgba = 0xffffff0f },
};

const patterns = blk: {
    @setEvalBranchQuota(100000);
    var out: [table.len]core.ThemePattern = undefined;
    for (table, &out) |e, *p| p.* = .{ .tags = e.tags, .linear = linear(e.rgba) };
    const final = out;
    break :blk final;
};

/// The theme, for a build's input.
pub const theme: core.Theme = .{ .patterns = &patterns };

/// `rgba` (red in the high byte) in linear light, alpha as it is.
fn linear(rgba: u32) core.RGBAf32 {
    const c = struct {
        fn channel(v: u32, shift: u5) f32 {
            return @as(f32, @floatFromInt((v >> shift) & 0xff)) / 255;
        }
    }.channel;
    return .{
        .r = rgl.color.gammaDecodeChannel(srgb, c(rgba, 24)),
        .g = rgl.color.gammaDecodeChannel(srgb, c(rgba, 16)),
        .b = rgl.color.gammaDecodeChannel(srgb, c(rgba, 8)),
        .a = c(rgba, 0),
    };
}
