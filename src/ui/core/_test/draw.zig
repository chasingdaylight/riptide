//! Tests: a small interface built, laid out and hovered, drawn into a
//! bucket and onto rgl's software surface with a real font; writes
//! `.zig-cache/tmp/riptide-ui-core.png` to look at.
//!
//! The reference's `ui_core` does not draw boxes; the debugger's own code
//! does. `drawBoxes` is a minimal stand-in for it, for this test only:
//! backgrounds, a hot highlight, borders and text, in tree order.

const std = @import("std");
const rstd = @import("rstd");
const core = @import("../__root__.zig");
const draw = @import("../../draw/__root__.zig");
const font = @import("../../font/__root__.zig");
const fonts = @import("../../font/_test/fonts.zig");
const harness = @import("harness.zig");

const testing = std.testing;
const rgl = rstd.rgl;
const flag = core.box_flag;
const Allocator = std.mem.Allocator;
const Box = core.Box;
const Harness = harness.Harness;
const RGBA = rgl.color.RGBA;
const RGBAf32 = core.RGBAf32;
const State = core.State;

const window_fill: RGBA = .{ .r = 24, .g = 24, .b = 30, .a = 255 };
const button_bg: RGBAf32 = .{ .r = 0.03, .g = 0.05, .b = 0.1, .a = 1 };
const button_border: RGBAf32 = .{ .r = 0.35, .g = 0.4, .b = 0.5, .a = 1 };
const button_text: RGBAf32 = .{ .r = 0.85, .g = 0.85, .b = 0.9, .a = 1 };
const label_text: RGBAf32 = .{ .r = 1, .g = 0.6, .b = 0.2, .a = 1 };
const hot_overlay: RGBAf32 = .{ .r = 1, .g = 1, .b = 1, .a = 0.3 };

/// Every box under `root`, in tree order: its background (lighter at the
/// top by its hot animation), its text, then its border.
fn drawBoxes(arena: Allocator, ui: *State, cache: *font.Cache, root: *Box, bucket: *draw.Bucket) !void {
    var it: ?*Box = root;
    while (it) |box| : (it = box.recDfPre(root).next) {
        if (box.has(flag.draw_background)) {
            const inst = try bucket.rect(arena, box.rect, box.background_color, 0, 0, 1);
            inst.corner_radii = box.corner_radii;
        }
        if (box.has(flag.draw_hot_effects) and box.hot_t > 0.01) {
            var top = hot_overlay;
            top.a *= box.hot_t;
            var bottom = top;
            bottom.a = 0;
            const inst = try bucket.rect(arena, box.rect, top, 0, 0, 1);
            inst.corner_radii = box.corner_radii;
            inst.colors[@backingInt(rgl.rect.Corner.bottom_left)] = bottom;
            inst.colors[@backingInt(rgl.rect.Corner.bottom_right)] = bottom;
        }
        if (box.has(flag.draw_text)) if (box.font) |f| {
            const trailer = try cache.runFromString(f, box.font_size, 0, 0, box.text_raster_flags, "...");
            const p = ui.textPosition(box);
            // the width left, from the text's start
            const max_x = box.rect.max.x - box.text_padding - p.x;
            try bucket.truncatedFancyRunList(arena, p, &box.display_fruns, max_x, trailer);
        };
        if (box.has(flag.draw_border)) {
            var color = box.border_color;
            // brighter while hot
            color.r += (1 - color.r) * 0.5 * box.hot_t;
            color.g += (1 - color.g) * 0.5 * box.hot_t;
            color.b += (1 - color.b) * 0.5 * box.hot_t;
            const inst = try bucket.rect(arena, box.rect, color, 0, 1, 1);
            inst.corner_radii = box.corner_radii;
        }
    }
}

fn button(ui: *State, name: []const u8) !core.Signal {
    _ = try ui.setNext(.pref_width, .px(160, 1));
    _ = try ui.setNext(.pref_height, .px(32, 1));
    _ = try ui.setNext(.text_alignment, .center);
    _ = try ui.setNext(.background_color, button_bg);
    _ = try ui.setNext(.border_color, button_border);
    _ = try ui.setNext(.text_color, button_text);
    try ui.pushCornerRadius(6);
    defer ui.popCornerRadius();
    const flags = flag.clickable | flag.draw_background | flag.draw_border | flag.draw_text | flag.draw_hot_effects;
    return ui.signalFromBox(try ui.buildBoxFromString(flags, name));
}

/// A column 20 from the left: a label, then two buttons.
fn build(ui: *State, sans: font.Tag) ![2]core.Signal {
    _ = try ui.push(.font, sans);
    defer _ = ui.pop(.font);
    _ = try ui.push(.font_size, 14);
    defer _ = ui.pop(.font_size);
    _ = try ui.spacer(.px(20, 1));
    _ = try ui.setNext(.pref_width, .px(200, 1));
    _ = try ui.setNext(.pref_height, .childrenSum(1));
    _ = try ui.columnBegin();
    _ = try ui.spacer(.px(12, 1));
    _ = try ui.setNext(.pref_width, .pct(1, 1));
    _ = try ui.setNext(.pref_height, .px(30, 1));
    _ = try ui.setNext(.text_padding, 4);
    _ = try ui.setNext(.text_color, label_text);
    _ = try ui.buildBoxFromString(flag.draw_text, "ui_core, drawn##label");
    _ = try ui.spacer(.px(8, 1));
    const hovered = try button(ui, "Hovered button");
    _ = try ui.spacer(.px(8, 1));
    const plain = try button(ui, "Plain button with a long caption");
    _ = ui.columnEnd();
    return .{ hovered, plain };
}

fn pixel(surface: *const rgl.Surface, x: f32, y: f32) RGBA {
    return surface.impl.sw.target.getPixel(@intFromFloat(x), @intFromFloat(y));
}

test "core: a label and two buttons, one hovered, drawn with a real font" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var cache: font.Cache = .init(testing.allocator);
    defer cache.deinit();
    const sans = try fonts.open(&cache, fonts.segoe);

    var h: Harness = .init(&cache);
    defer h.deinit();
    var sigs: [2]core.Signal = undefined;
    for (0..4) |i| {
        // the first button is at x 20 to 180, y 50 to 82
        if (i == 1) try h.moveMouse(100, 66);
        const ui = try h.begin();
        sigs = try build(ui, sans);
        try h.end();
    }
    const hovered = sigs[0].box;
    const plain = sigs[1].box;
    try testing.expect(sigs[0].hovering() and !sigs[1].hovering());
    try harness.expectRect(.{ 20, 50, 180, 82 }, hovered);
    try harness.expectRect(.{ 20, 90, 180, 122 }, plain);
    try testing.expectEqual(@as(f32, 0.875), hovered.hot_t);
    try testing.expectEqual(@as(f32, 0), plain.hot_t);
    // the text is measured: centered in the first, cut short in the second
    try testing.expect(hovered.display_fruns.dim.x > 50 and hovered.display_fruns.dim.x < 140);
    try testing.expect(plain.display_fruns.dim.x > 160);

    var bucket: draw.Bucket = .empty;
    const root = h.state.rootBox() orelse return error.TestUnexpectedResult;
    try drawBoxes(arena, &h.state, &cache, root, &bucket);
    var surface = try rgl.Surface.init(arena, 240, 140, .{ .sw = .{ .fill = window_fill } });
    try draw.submit(&surface, &bucket);

    // the hovered button is lighter at the top than the other one
    const hot_px = pixel(&surface, 30, 54);
    const plain_px = pixel(&surface, 30, 94);
    try testing.expect(hot_px.r > plain_px.r + 20);
    // right of the buttons, the window: the long caption is cut short
    for (50..123) |y| for (182..240) |x| {
        try testing.expect(pixel(&surface, @floatFromInt(x), @floatFromInt(y)).equals(window_fill));
    };

    const png = try rgl.codecs.png.encode(arena, &surface.impl.sw.target);
    const dir = std.Io.Dir.cwd();
    try dir.createDirPath(testing.io, ".zig-cache/tmp");
    try dir.writeFile(testing.io, .{ .sub_path = ".zig-cache/tmp/riptide-ui-core.png", .data = png });
}
