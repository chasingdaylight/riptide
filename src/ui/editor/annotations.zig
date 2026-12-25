//! A column of short notes on lines, after the debugger's margins and
//! before the line numbers, floating as they do: a version control's blame
//! (its commit, author and date), each note in a color of the theme's.

const std = @import("std");
const rstd = @import("rstd");
const core = @import("../core/__root__.zig");

const State = core.State;
const flag = core.box_flag;
const fnt = rstd.rgl.font.cache;

/// A line's note; none where its text is empty.
pub const Annotation = struct {
    text: []const u8 = "",
    /// The theme's tag the note is drawn in (`weak`, `neutral`); the
    /// text's own color for none.
    tag: []const u8 = "",
};

pub const Params = struct {
    /// By line, from 0; lines past its end have none.
    notes: []const Annotation,
    /// The line each row shows, and which of its rows each is where lines
    /// wrap (none at all where they do not).
    rows: []const u64,
    parts: []const u32 = &.{},
    line_height: f32,
    width: f32,
    float_off: f32,
    font: fnt.Tag,
    font_size: f32,
};

/// The column's width for `notes`: the longest note's columns of
/// `column_width` pixels, and two more; 0 for none.
pub fn width(notes: []const Annotation, column_width: f32) f32 {
    var most: usize = 0;
    for (notes) |n| most = @max(most, n.text.len);
    if (most == 0) return 0;
    return @floor(column_width * @as(f32, @floatFromInt(most + 2)));
}

/// Builds the column.
pub fn build(ui: *State, p: Params) fnt.Error!void {
    const all_height = p.line_height * @as(f32, @floatFromInt(p.rows.len));
    _ = try ui.pushTag("floating");
    defer _ = ui.popTag();
    _ = try ui.setNext(.fixed_x, @floor(p.float_off));
    _ = try ui.setNext(.pref_width, .px(p.width, 1));
    _ = try ui.setNext(.pref_height, .px(all_height, 1));
    _ = try ui.setNext(.flags, flag.draw_side_right);
    _ = try ui.columnBegin();
    defer _ = ui.columnEnd();
    _ = try ui.push(.pref_height, .px(p.line_height, 1));
    defer _ = ui.pop(.pref_height);
    _ = try ui.push(.font, p.font);
    defer _ = ui.pop(.font);
    _ = try ui.push(.font_size, p.font_size);
    defer _ = ui.pop(.font_size);
    _ = try ui.push(.text_padding, @floor(p.font_size / 2));
    defer _ = ui.pop(.text_padding);
    for (p.rows, 0..) |line, i| {
        // a wrapped line's note on its first row only
        const first = p.parts.len == 0 or p.parts[i] == 0;
        const n: Annotation = if (first and line < p.notes.len) p.notes[@intCast(line)] else .{};
        if (n.text.len == 0) {
            _ = try ui.buildBoxFromKey(0, .zero);
            continue;
        }
        if (n.tag.len != 0) _ = try ui.setNextTag(n.tag);
        _ = try ui.buildBoxFromPrint(flag.draw_text, "{s}##note_{d}", .{ n.text, line });
    }
}
