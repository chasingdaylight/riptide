//! The icon font: one composite font of the sets of `table.zig`, built
//! into the program, which draws each icon's letter with its glyph, as the
//! RAD Debugger's `icons.ttf` draws its letters (`RD_FontSlot_Icons`).

const std = @import("std");
const fnt = @import("rstd").rgl.font.cache;
const files = @import("icon_fonts");
const core = @import("../core/__root__.zig");
const table = @import("table.zig");
const widgets = @import("widgets.zig");

pub const Set = table.Set;
pub const Kind = table.Kind;
pub const Icon = table.Icon;
pub const icons = table.icons;

pub const Error = fnt.CompositeError;

/// The bytes of `set`'s font.
pub fn fontData(set: Set) []const u8 {
    return switch (set) {
        .codicons => files.codicons,
        .font_awesome_4 => files.font_awesome_4,
        .elusive_icons => files.elusive_icons,
        .phosphor => files.phosphor,
        .material_design_icons_7 => files.material_design_icons_7,
    };
}

/// The icon font in `cache`: Codicons, with each icon's letter drawn by
/// its glyph in its set's font.
pub fn open(cache: *fnt.Cache) Error!fnt.Tag {
    var tags: std.EnumArray(Set, fnt.Tag) = undefined;
    for (std.enums.values(Set)) |set| tags.set(set, try cache.tagFromData(fontData(set)));
    var mappings: [icons.values.len]fnt.Mapping = undefined;
    for (&mappings, icons.values) |*m, icon| m.* = .{ .codepoint = icon.letter[0], .font = tags.get(icon.set), .source = icon.codepoint };
    return cache.tagFromComposite(tags.get(.codicons), &mappings);
}

pub const text = widgets.text;
pub const pushFont = widgets.pushFont;
pub const popFont = widgets.popFont;
pub const setNextFont = widgets.setNextFont;
pub const label = widgets.label;
pub const errorLabel = widgets.errorLabel;
pub const button = widgets.button;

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
