//! The icon font: RIPTIDE's own, which the build makes from `icons.zon`
//! and the program embeds; it draws each icon's letter with its glyph, as
//! the RAD Debugger's `icons.ttf` draws its letters (`RD_FontSlot_Icons`).

const fnt = @import("rstd").rgl.font.cache;
const made = @import("icon_font");
const core = @import("../core/__root__.zig");
const table = @import("table.zig");
const widgets = @import("widgets.zig");

pub const Kind = table.Kind;
pub const Icon = table.Icon;
pub const icons = table.icons;

pub const Error = fnt.Face.Error;

/// The icon font's bytes, and its license list (`licenses/icons.txt`).
pub const font_data = made.font;
pub const license = made.license;

/// The icon font in `cache`.
pub fn open(cache: *fnt.Cache) Error!fnt.Tag {
    return cache.tagFromData(font_data);
}

pub const text = widgets.text;
pub const pushFont = widgets.pushFont;
pub const popFont = widgets.popFont;
pub const setNextFont = widgets.setNextFont;
pub const label = widgets.label;
pub const errorLabel = widgets.errorLabel;
pub const button = widgets.button;
pub const pushIcon = widgets.pushIcon;
pub const pushTitleIcon = widgets.pushTitleIcon;

/// The interface core's icons in `font`, as `rd_frame` gives them
/// (`src/raddbg/raddbg_core.c`, d33d0a49): its arrows are the scroll
/// triangles.
pub fn info(font: fnt.Tag) core.IconInfo {
    var out: core.IconInfo = .{ .icon_font = font };
    const map = [_]struct { core.IconKind, Kind }{
        .{ .right_arrow, .right_scroll },
        .{ .down_arrow, .down_scroll },
        .{ .left_arrow, .left_scroll },
        .{ .up_arrow, .up_scroll },
        .{ .right_caret, .right_caret },
        .{ .down_caret, .down_caret },
        .{ .left_caret, .left_caret },
        .{ .up_caret, .up_caret },
        .{ .check_hollow, .check_hollow },
        .{ .check_filled, .check_filled },
    };
    for (map) |e| out.icon_kind_text_map.set(e[0], text(e[1]));
    return out;
}

test {
    _ = @import("_test/icons.zig");
}
