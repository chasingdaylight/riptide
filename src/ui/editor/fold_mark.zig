//! A line's number with its fold mark: the expanders' caret
//! (`ui_expander`, `src/ui/ui_basic_widgets.c`, commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools) after it,
//! open or closed, in the icon font, or the text font where there is none.

const rstd = @import("rstd");
const core = @import("../core/__root__.zig");
const icons = @import("../icons/__root__.zig");

const FStrList = rstd.rgl.drawlist.FStrList;
const FStrParams = rstd.rgl.drawlist.FStrParams;
const fnt = rstd.rgl.font.cache;

pub const Mark = enum { none, open, closed };

/// Shows in `box` the number `num`, right-aligned in `digits`, and `mark`.
pub fn equip(ui: *core.State, box: *core.Box, font: fnt.Tag, size: f32, digits: u64, num: u64, mark: Mark) fnt.Error!void {
    const arena = ui.buildArena();
    const params: FStrParams = .{ .font = font, .raster_flags = ui.top(.text_raster_flags), .color = box.text_color, .size = size };
    var list: FStrList = .empty;
    try list.push(arena, .{ .string = try arena.print("{[0]d: >[1]} ", .{ num, digits }), .params = params });
    if (mark != .none) {
        var icon = params;
        icon.font = ui.iconFont() orelse font;
        icon.raster_flags = .{ .smooth = true };
        try list.push(arena, .{ .string = icons.text(if (mark == .open) .down_caret else .right_caret), .params = icon });
    }
    try ui.equipDisplayFstrs(box, &list);
}
