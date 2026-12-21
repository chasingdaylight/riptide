//! What a build is given besides its events: the icons, the theme of
//! colors matched by tags, and the animation rates.
//!
//! After `UI_IconKind`, `UI_IconInfo`, `UI_ThemePattern`, `UI_Theme`,
//! `UI_AnimationInfo` and `UI_FocusKind` (`src/ui/ui_core.h`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const base = @import("base.zig");
const font = @import("../font/__root__.zig");

/// `UI_IconKind`, without its null kind.
pub const IconKind = enum {
    right_arrow,
    down_arrow,
    left_arrow,
    up_arrow,
    right_caret,
    down_caret,
    left_caret,
    up_caret,
    check_hollow,
    check_filled,
};

/// `UI_IconInfo`: the icon font and the text of each icon in it.
pub const IconInfo = struct {
    icon_font: ?font.Tag = null,
    icon_kind_text_map: std.EnumArray(IconKind, []const u8) = .initFill(""),
};

/// A color, for the boxes whose tags include all of `tags`
/// (`UI_ThemePattern`). The last tag looked up is the color's name
/// (`"background"`, `"text"`, `"border"`).
pub const ThemePattern = struct {
    tags: []const []const u8,
    /// Linear light, straight alpha.
    linear: base.RGBAf32,
};

/// `UI_Theme`
pub const Theme = struct {
    patterns: []const ThemePattern = &.{},
};

/// The rates, per frame, at which interaction states fade in and out
/// (`UI_AnimationInfo`).
pub const AnimationInfo = struct {
    hot_animation_rate: f32 = 1,
    active_animation_rate: f32 = 1,
    focus_animation_rate: f32 = 1,
    tooltip_animation_rate: f32 = 1,
    menu_animation_rate: f32 = 1,
    scroll_animation_rate: f32 = 1,
};

/// Whether a box takes the focus (`UI_FocusKind`). `none` leaves it to the
/// box's position in the focus tree; `root` starts a new focus tree.
pub const FocusKind = enum { none, off, on, root };
