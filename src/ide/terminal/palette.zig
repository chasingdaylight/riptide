//! The terminal's sixteen basic colors (SGR 30 to 37, 90 to 97 and their
//! backgrounds; #358, #383): the theme's `terminal_` colors, and for any
//! it does not set, Material Dark on a dark background and Material Light
//! on a light one.
//!
//! Material Dark: emanspeaks's alacritty and wezterm settings (#358).
//! Material Light: the scheme "Material" of mbadolato/iTerm2-Color-Schemes
//! (`alacritty/Material.toml`, commit 4a5043e8).

// cspell:ignore mbadolato

/// The theme's names of the colors 0 to 15.
pub const names = [16][]const u8{
    "terminal_black",        "terminal_red",            "terminal_green",        "terminal_yellow",
    "terminal_blue",         "terminal_magenta",        "terminal_cyan",         "terminal_white",
    "terminal_bright_black", "terminal_bright_red",     "terminal_bright_green", "terminal_bright_yellow",
    "terminal_bright_blue",  "terminal_bright_magenta", "terminal_bright_cyan",  "terminal_bright_white",
};

/// sRGB, red in the high byte, as a theme's values without their alpha.
pub const material_dark = [16]u24{
    0x212121, 0xb7141f, 0x457b24, 0xf6981e, 0x134eb2, 0x701aa2, 0x0e717c, 0xefefef,
    0x4f4f4f, 0xe83b3f, 0x7aba3a, 0xffea2e, 0x54a4f3, 0xaa4dbc, 0x26bbd1, 0xd9d9d9,
};

pub const material_light = [16]u24{
    0x212121, 0xb7141f, 0x457b24, 0xf6981e, 0x134eb2, 0x560088, 0x0e717c, 0xafafaf,
    0x424242, 0xe83b3f, 0x7aba3a, 0xbfaa00, 0x54a4f3, 0xaa4dbc, 0x26bbd1, 0xd9d9d9,
};

/// The default palette for a background of linear `r`, `g` and `b`: the
/// light one where its luminance is past the middle gray's (L* of 50).
pub fn defaults(r: f32, g: f32, b: f32) *const [16]u24 {
    const luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    return if (luminance > 0.184) &material_light else &material_dark;
}
