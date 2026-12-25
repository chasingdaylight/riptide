//! Tests: a few widgets built with a theme and a real font, drawn onto
//! rgl's software surface through `paint.drawUi`; writes
//! `.zig-cache/tmp/riptide-ui-widgets.png` to look at.

const std = @import("std");
const rstd = @import("rstd");
const core = @import("../../core/__root__.zig");
const fonts = @import("../../core/_test/fonts.zig");
const harness = @import("../../core/_test/harness.zig");
const paint = @import("../../paint/__root__.zig");
const png = @import("../../paint/_test/png.zig");
const w = @import("../__root__.zig");

const testing = std.testing;
const rgl = rstd.rgl;
const draw = rgl.drawlist;
const font = rgl.font.cache;
const Harness = harness.Harness;
const RGBA = rgl.color.RGBA;
const RGBAf32 = core.RGBAf32;
const State = core.State;

const window_fill: RGBA = .{ .r = 24, .g = 24, .b = 30, .a = 255 };
const border: RGBAf32 = .{ .r = 0.35, .g = 0.4, .b = 0.5, .a = 1 };

const theme: core.Theme = .{ .patterns = &.{
    .{ .tags = &.{"background"}, .linear = .{ .r = 0.03, .g = 0.05, .b = 0.1, .a = 1 } },
    .{ .tags = &.{"text"}, .linear = .{ .r = 0.85, .g = 0.85, .b = 0.9, .a = 1 } },
    .{ .tags = &.{"border"}, .linear = border },
    .{ .tags = &.{"cursor"}, .linear = .{ .r = 0.4, .g = 0.9, .b = 0.4, .a = 1 } },
    .{ .tags = &.{"selection"}, .linear = .{ .r = 0.2, .g = 0.4, .b = 0.9, .a = 0.5 } },
} };

/// What the test looks at after the last frame.
const Built = struct {
    button: core.Signal,
    image: core.Signal,
    line_edit: core.Signal,
    sat_val: core.Signal,
};

/// Two columns 20 from the left and the top, 20 apart.
fn build(ui: *State, sans: font.Tag, texture: *const rgl.RgbaImage, edit: *w.Edit, pt: *core.ScrollPt) !Built {
    _ = try ui.push(.font, sans);
    defer _ = ui.pop(.font);
    _ = try ui.push(.font_size, 14);
    defer _ = ui.pop(.font_size);
    _ = try ui.spacer(.px(20, 1));
    const built = try leftColumn(ui, texture, edit);
    _ = try ui.spacer(.px(20, 1));
    try rightColumn(ui, pt);
    return built;
}

/// A scroll list of twenty items, 200 by 140, scrolled to the fifth.
fn rightColumn(ui: *State, pt: *core.ScrollPt) !void {
    _ = try ui.setNext(.pref_width, .px(200, 1));
    _ = try ui.setNext(.pref_height, .childrenSum(1));
    _ = try ui.columnBegin();
    defer _ = ui.columnEnd();
    _ = try ui.spacer(.px(20, 1));
    const params: w.ScrollListParams = .{
        .dim_px = .{ .x = 200, .y = 140 },
        .row_height_px = 28,
        .cursor_range = .{ .{}, .{ .max = 20 } },
        .item_range = .{ .max = 20 },
    };
    _ = try ui.push(.pref_width, .pct(1, 1));
    defer _ = ui.pop(.pref_width);
    {
        const sl = try w.scrollListBegin(ui, &params, pt, null, null);
        defer sl.end(ui);
        var i = sl.visible_row_range.min;
        while (i < sl.visible_row_range.max) : (i += 1) {
            _ = try w.button(ui, try ui.buildArena().print("Item {d}", .{i}));
        }
    }
    _ = try ui.spacer(.px(12, 1));
    try table(ui);
}

/// A table of two rows of three cells, a fifth, two fifths and two fifths.
fn table(ui: *State) !void {
    var pcts = [_]f32{ 0.2, 0.4, 0.4 };
    var t = try w.tableBegin(ui, &pcts, "table");
    defer t.end(ui);
    const cells = [2][3][]const u8{ .{ "#", "Name", "Value" }, .{ "1", "width", "200" } };
    for (cells) |row| {
        _ = try t.vectorBegin(ui);
        for (row) |text| {
            _ = try t.cellBegin(ui);
            _ = try w.label(ui, text);
            _ = t.cellEnd(ui);
        }
        _ = t.vectorEnd(ui);
    }
}

/// A column: a label, a button, a divider, an expander beside a sort
/// header, an image, a line edit in a row that navigates it, and color
/// pickers.
fn leftColumn(ui: *State, texture: *const rgl.RgbaImage, edit: *w.Edit) !Built {
    _ = try ui.setNext(.pref_width, .px(240, 1));
    _ = try ui.setNext(.pref_height, .childrenSum(1));
    _ = try ui.columnBegin();
    defer _ = ui.columnEnd();
    _ = try ui.push(.pref_width, .pct(1, 1));
    defer _ = ui.pop(.pref_width);
    _ = try ui.push(.pref_height, .px(28, 1));
    defer _ = ui.pop(.pref_height);
    _ = try ui.push(.text_padding, 4);
    defer _ = ui.pop(.text_padding);

    _ = try ui.spacer(.px(20, 1));
    _ = try w.label(ui, "Labels, buttons and dividers");
    const button = try w.button(ui, "Hovered button");
    try w.divider(ui, .px(16, 1));
    {
        _ = try ui.setNext(.pref_height, .px(28, 1));
        _ = try ui.rowBegin();
        defer _ = ui.rowEnd();
        _ = try ui.setNext(.pref_width, .px(28, 1));
        _ = try w.expander(ui, true, "expander");
        _ = try ui.setNext(.pref_width, .px(120, 1));
        _ = try w.sortHeader(ui, true, true, "Sorted by name");
    }
    _ = try ui.spacer(.px(8, 1));
    _ = try ui.setNext(.pref_width, .px(64, 1));
    _ = try ui.setNext(.pref_height, .px(32, 1));
    const image = try w.image(ui, texture, .nearest, .{ .max = .{ .x = 4, .y = 2 } }, .{ .r = 1, .g = 1, .b = 1, .a = 1 }, 0, "image");
    _ = try ui.spacer(.px(8, 1));
    _ = try ui.push(.focus_hot, .on);
    defer _ = ui.pop(.focus_hot);
    _ = try ui.push(.focus_active, .on);
    defer _ = ui.pop(.focus_active);
    _ = try ui.setNext(.pref_height, .px(40, 1));
    _ = try ui.setNext(.flags, core.box_flag.default_focus_nav_x);
    _ = try ui.namedRowBegin("edit row");
    // the text inside as tall as the row, as the reference's callers have
    // it, since the selection is centered in the row
    _ = try ui.push(.pref_height, .px(40, 1));
    const line_edit = try w.lineEdit(ui, edit, "", "edit");
    _ = ui.pop(.pref_height);
    _ = ui.rowEnd();
    _ = try ui.spacer(.px(8, 1));
    const sat_val = try pickers(ui);
    return .{ .button = button, .image = image, .line_edit = line_edit, .sat_val = sat_val };
}

/// A row of color pickers, 80 tall: saturation and value 120 wide, then hue
/// and alpha 20 wide each.
fn pickers(ui: *State) !core.Signal {
    _ = try ui.setNext(.pref_height, .px(80, 1));
    _ = try ui.rowBegin();
    defer _ = ui.rowEnd();
    _ = try ui.push(.pref_height, .px(80, 1));
    defer _ = ui.pop(.pref_height);
    var hue: f32 = 0.6;
    var sat: f32 = 0.7;
    var val: f32 = 0.8;
    var alpha: f32 = 0.5;
    _ = try ui.setNext(.pref_width, .px(120, 1));
    const sat_val = try w.satValPicker(ui, hue, &sat, &val, "sat val");
    _ = try ui.spacer(.px(8, 1));
    _ = try ui.setNext(.pref_width, .px(20, 1));
    _ = try w.huePicker(ui, &hue, sat, val, "hue");
    _ = try ui.spacer(.px(8, 1));
    _ = try ui.setNext(.pref_width, .px(20, 1));
    _ = try w.alphaPicker(ui, &alpha, "alpha");
    return sat_val;
}

fn pixel(surface: *const rgl.Surface, x: f32, y: f32) RGBA {
    return surface.impl.sw.target.getPixel(@intFromFloat(x), @intFromFloat(y));
}

test "widgets: a few widgets drawn with a real font" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var cache: font.Cache = .init(testing.allocator);
    defer cache.deinit();
    const sans = try fonts.open(&cache, fonts.segoe);

    // four colored texels across, two down
    var texture = try rgl.RgbaImage.init(arena, 4, 2, null);
    const texels = [_]RGBA{ .{ .r = 255, .g = 0, .b = 0, .a = 255 }, .{ .r = 0, .g = 255, .b = 0, .a = 255 }, .{ .r = 0, .g = 0, .b = 255, .a = 255 }, .{ .r = 255, .g = 255, .b = 0, .a = 255 } };
    for (0..2) |y| for (texels, 0..) |t, x| texture.setPixel(@intCast(x), @intCast(y), t);

    var h: Harness = .init(&cache);
    defer h.deinit();
    h.theme = theme;
    h.icon_info.icon_font = sans;
    h.icon_info.icon_kind_text_map.set(.up_arrow, "^");
    h.icon_info.icon_kind_text_map.set(.down_arrow, "v");
    var buf: [32]u8 = undefined;
    var edit: w.Edit = .{ .buffer = &buf };
    var pt: core.ScrollPt = .{ .idx = 4 };
    var built: Built = undefined;
    for (0..12) |i| {
        // the line edit is at y 168 to 208, the button at 48 to 76
        if (i == 1) {
            try h.moveMouse(100, 188);
            try h.press(.left);
            try h.release(.left);
            try h.press(.left);
            try h.release(.left);
        }
        if (i == 3) {
            try h.push(.{ .kind = .text, .string = "a line edit" });
            try h.push(.{ .kind = .navigate, .delta_2s32 = .{ .x = -1, .y = 0 }, .delta_unit = .word, .flags = core.event_flag.keep_mark });
            try h.moveMouse(100, 62);
        }
        const ui = try h.begin();
        built = try build(ui, sans, &texture, &edit, &pt);
        try h.end();
    }
    try testing.expect(built.button.hovering());
    try harness.expectRect(.{ 20, 48, 260, 76 }, built.button.box);
    try harness.expectRect(.{ 20, 168, 260, 208 }, built.line_edit.box);
    try testing.expectEqualStrings("a line edit", edit.text());
    try testing.expectEqual(@as(u64, 7), edit.cursor);
    try testing.expectEqual(@as(u64, 11), edit.mark);

    var bucket: draw.Bucket = .empty;
    try paint.drawUi(&h.state, arena, &bucket, .{});
    var surface = try rgl.Surface.init(arena, 520, 330, .{ .sw = .{ .fill = window_fill } });
    try draw.submit(testing.allocator, &surface, &bucket);
    try png.write(arena, &surface, ".zig-cache/tmp/riptide-ui-widgets.png");

    // the image's first and last columns of texels
    const r = built.image.box.rect;
    const first = pixel(&surface, r.min.x + 4, r.min.y + 4);
    const last = pixel(&surface, r.max.x - 4, r.min.y + 4);
    try testing.expect(first.r > 200 and first.g < 50);
    try testing.expect(last.r > 200 and last.g > 200 and last.b < 50);

    // the saturation and value square's top right: the hue, a blue
    const sv = built.sat_val.box.rect;
    const hue = pixel(&surface, sv.max.x - 4, sv.min.y + 4);
    try testing.expect(hue.b > 200 and hue.g > hue.r);
}
