//! Tests: synthetic frames built, laid out and drawn by `drawUi` into a
//! bucket and onto rgl's software surface; one writes
//! `.zig-cache/tmp/riptide-ui-paint.png` to look at.

const std = @import("std");
const rstd = @import("rstd");
const core = @import("../../core/__root__.zig");
const paint = @import("../__root__.zig");
const fonts = @import("../../core/_test/fonts.zig");
const harness = @import("../../core/_test/harness.zig");

const testing = std.testing;
const rgl = rstd.rgl;
const draw = rgl.drawlist;
const flag = core.box_flag;
const font = rgl.font.cache;
const Allocator = std.mem.Allocator;
const Harness = harness.Harness;
const RGBA = rgl.color.RGBA;
const RGBAf32 = core.RGBAf32;
const State = core.State;

// linear light; the window's background is dark gray, borders lighter
const theme_patterns = [_]core.ThemePattern{
    .{ .tags = &.{"background"}, .linear = .{ .r = 0.02, .g = 0.02, .b = 0.02, .a = 1 } },
    .{ .tags = &.{"border"}, .linear = .{ .r = 0.5, .g = 0.5, .b = 0.5, .a = 1 } },
    .{ .tags = &.{"text"}, .linear = .{ .r = 1, .g = 1, .b = 1, .a = 1 } },
    .{ .tags = &.{"hover"}, .linear = .{ .r = 1, .g = 1, .b = 1, .a = 1 } },
    .{ .tags = &.{"drop_shadow"}, .linear = .{ .r = 0, .g = 0, .b = 0, .a = 0.5 } },
};
const red: RGBAf32 = .{ .r = 1, .g = 0, .b = 0, .a = 1 };
const blue: RGBAf32 = .{ .r = 0, .g = 0, .b = 1, .a = 1 };

/// A frame's draw list and the surface it was drawn on.
const Drawn = struct {
    bucket: draw.Bucket,
    surface: rgl.Surface,

    fn px(self: *const Drawn, x: u32, y: u32) RGBA {
        return self.surface.impl.sw.target.getPixel(x, y);
    }

    /// The rectangles of the UI passes not wholly transparent, in order:
    /// not those of the closed context menu's root.
    fn instances(self: *const Drawn, arena: Allocator) ![]rgl.rect.Instance {
        var out: std.ArrayList(rgl.rect.Instance) = .empty;
        for (self.bucket.passes.items.items) |pass| switch (pass) {
            .ui => |ui| for (ui.rects.items) |group| if (group.params.transparency < 1) {
                for (group.batches.batches.items) |b| try out.appendSlice(arena, b.items());
            },
            else => {},
        };
        return out.items;
    }
};

fn drawFrame(arena: Allocator, ui: *State) !Drawn {
    var d: Drawn = .{ .bucket = .empty, .surface = undefined };
    try paint.drawUi(ui, arena, &d.bucket, .{});
    d.surface = try rgl.Surface.init(arena, 400, 300, .{ .sw = .{ .fill = .{ .r = 255, .g = 0, .b = 255, .a = 255 } } });
    try draw.submit(&d.surface, &d.bucket);
    return d;
}

/// A box at (x, y) of a fixed size, floating in its parent.
fn fixedBox(ui: *State, flags: core.BoxFlags, name: []const u8, x: f32, y: f32, w: f32, h: f32) !*core.Box {
    _ = try ui.setNext(.fixed_x, x);
    _ = try ui.setNext(.fixed_y, y);
    _ = try ui.setNext(.fixed_width, w);
    _ = try ui.setNext(.fixed_height, h);
    return ui.buildBoxFromString(flags, name);
}

test "paint: the window's background and border, a box's background and border" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var h: Harness = .init(null);
    defer h.deinit();
    h.theme = .{ .patterns = &theme_patterns };

    const ui = try h.begin();
    _ = try ui.setNext(.background_color, red);
    _ = try fixedBox(ui, flag.draw_background | flag.draw_border, "box", 100, 100, 50, 40);
    try h.end();
    const d = try drawFrame(arena, &h.state);

    // window: border on its edge, background inside
    const edge = d.px(0, 150);
    const inside = d.px(50, 150);
    try testing.expect(edge.r > 150 and edge.r == edge.g);
    try testing.expect(inside.r < 50 and inside.r == inside.b);
    // the box: red within, the gray border one pixel outside its rectangle
    try testing.expect(d.px(125, 120).equals(.{ .r = 255, .g = 0, .b = 0, .a = 255 }));
    const border = d.px(99, 120);
    // over the edge of the background, padded by a pixel as the reference
    try testing.expect(border.r > inside.r + 40 and border.g > inside.g + 20 and border.g == border.b);
    try testing.expect(d.px(97, 120).equals(inside));
}

test "paint: a clipping box keeps its children's drawing inside it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var h: Harness = .init(null);
    defer h.deinit();
    h.theme = .{ .patterns = &theme_patterns };

    for ([_]bool{ true, false }) |clips| {
        const ui = try h.begin();
        const parent = try fixedBox(ui, if (clips) flag.clip else 0, "parent", 50, 50, 100, 100);
        _ = try ui.push(.parent, parent);
        _ = try ui.setNext(.background_color, blue);
        _ = try fixedBox(ui, flag.draw_background, "child", 50, 50, 200, 200);
        _ = ui.pop(.parent);
        try h.end();
        const d = try drawFrame(arena, &h.state);

        const blue_px: RGBA = .{ .r = 0, .g = 0, .b = 255, .a = 255 };
        try testing.expect(d.px(120, 120).equals(blue_px));
        // the clip is the parent's rectangle less a pixel
        try testing.expectEqual(!clips, d.px(170, 170).equals(blue_px));
        try testing.expect(d.px(148, 120).equals(blue_px));
        try testing.expectEqual(!clips, d.px(149, 120).equals(blue_px));
    }
}

test "paint: a parent's border is drawn after its children, over them" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var h: Harness = .init(null);
    defer h.deinit();
    h.theme = .{ .patterns = &theme_patterns };

    const ui = try h.begin();
    _ = try ui.setNext(.border_color, red);
    const parent = try fixedBox(ui, flag.draw_border, "parent", 50, 50, 100, 100);
    _ = try ui.push(.parent, parent);
    _ = try ui.setNext(.background_color, blue);
    _ = try fixedBox(ui, flag.draw_background, "child", 0, 0, 100, 100);
    _ = ui.pop(.parent);
    try h.end();
    const d = try drawFrame(arena, &h.state);

    const insts = try d.instances(arena);
    // window background, window border, the child's background, the parent's border
    try testing.expectEqual(@as(usize, 4), insts.len);
    try testing.expectEqual(blue, insts[2].colors[0]);
    try testing.expectEqual(red, insts[3].colors[0]);
    try testing.expectEqual(@as(f32, 1), insts[3].border_thickness);
    try testing.expectEqual(@as(f32, 49), insts[3].dst.min.x);
}

test "paint: a hot box is lit and shadowed, a pressed one shaded inward" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var h: Harness = .init(null);
    defer h.deinit();
    h.theme = .{ .patterns = &theme_patterns };

    const flags = flag.clickable | flag.draw_background | flag.draw_hot_effects | flag.draw_active_effects;
    var frames: [3]Drawn = undefined;
    for (0..5) |i| {
        if (i == 1) try h.moveMouse(120, 120);
        if (i == 3) try h.press(.left);
        const ui = try h.begin();
        _ = try ui.setNext(.background_color, blue);
        _ = ui.signalFromBox(try fixedBox(ui, flags, "button", 100, 100, 50, 40));
        try h.end();
        if (i % 2 == 0) frames[i / 2] = try drawFrame(arena, &h.state);
    }
    // the shadow outside, the background's middle, its top edge
    const cold = frames[0];
    const hot = frames[1];
    const pressed = frames[2];
    try testing.expect(hot.px(153, 120).r < cold.px(153, 120).r);
    try testing.expect(hot.px(125, 120).r > cold.px(125, 120).r);
    try testing.expect(pressed.px(125, 101).b < hot.px(125, 101).b);
    // the shades from the edges: 60 percent of the box, two font sizes at most; empty while not pressed
    const insts = try pressed.instances(arena);
    const top = insts[insts.len - 4];
    try testing.expectEqual(@as(f32, 100), top.dst.min.y);
    try testing.expectEqual(@as(f32, 100 + 40 * 0.6), top.dst.max.y);
    for ((try cold.instances(arena))[4..]) |inst| try testing.expectEqual(@as(f32, 0), inst.dst.size().x * inst.dst.size().y);
}

test "paint: a drop shadow darkens below and right of its box" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var h: Harness = .init(null);
    defer h.deinit();
    h.theme = .{ .patterns = &theme_patterns };

    const ui = try h.begin();
    _ = try fixedBox(ui, flag.draw_drop_shadow, "box", 100, 100, 50, 40);
    try h.end();
    const d = try drawFrame(arena, &h.state);
    const plain = d.px(50, 50);
    try testing.expect(d.px(152, 142).r < plain.r);
    try testing.expect(d.px(50, 50).equals(plain));
}

test "paint: text is cut short with an ellipsis, unless truncation is off" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var cache: font.Cache = .init(testing.allocator);
    defer cache.deinit();
    const sans = try fonts.open(&cache, fonts.segoe);
    var h: Harness = .init(&cache);
    defer h.deinit();
    h.theme = .{ .patterns = &theme_patterns };

    var counts: [2]usize = undefined;
    for ([_]bool{ false, true }, 0..) |no_trunc, i| {
        const ui = try h.begin();
        _ = try ui.push(.font, sans);
        _ = try ui.push(.font_size, 11);
        const extra: core.BoxFlags = if (no_trunc) flag.disable_text_trunc else 0;
        const box = try fixedBox(ui, flag.draw_text | extra, "A caption much longer than its box", 100, 100, 60, 20);
        try h.end();
        const d = try drawFrame(arena, &h.state);
        counts[i] = (try d.instances(arena)).len;
        if (!no_trunc) {
            // nothing lit right of the box
            const bg = d.px(50, 110);
            for (100..120) |y| for (161..200) |x| {
                try testing.expect(d.px(@intCast(x), @intCast(y)).equals(bg));
            };
            try testing.expect(box.display_fruns.dim.x > 100);
        }
    }
    try testing.expect(counts[1] > counts[0] + 10);
}

fn button(ui: *State, name: []const u8) !core.Signal {
    _ = try ui.setNext(.pref_width, .px(160, 1));
    _ = try ui.setNext(.pref_height, .px(32, 1));
    _ = try ui.setNext(.text_alignment, .center);
    _ = try ui.setNext(.background_color, .{ .r = 0.03, .g = 0.05, .b = 0.1, .a = 1 });
    try ui.pushCornerRadius(6);
    defer ui.popCornerRadius();
    const flags = flag.clickable | flag.draw_background | flag.draw_border | flag.draw_text | flag.draw_hot_effects;
    return ui.signalFromBox(try ui.buildBoxFromString(flags, name));
}

test "paint: a label and two buttons, one hovered, drawn with a real font" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var cache: font.Cache = .init(testing.allocator);
    defer cache.deinit();
    const sans = try fonts.open(&cache, fonts.segoe);
    var h: Harness = .init(&cache);
    defer h.deinit();
    h.theme = .{ .patterns = &theme_patterns };

    var sigs: [2]core.Signal = undefined;
    for (0..4) |i| {
        // the first button is at x 20 to 180, y 50 to 82
        if (i == 1) try h.moveMouse(100, 66);
        const ui = try h.begin();
        _ = try ui.push(.font, sans);
        _ = try ui.push(.font_size, 11);
        _ = try ui.spacer(.px(20, 1));
        _ = try ui.setNext(.pref_width, .px(200, 1));
        _ = try ui.setNext(.pref_height, .childrenSum(1));
        _ = try ui.columnBegin();
        _ = try ui.spacer(.px(12, 1));
        _ = try ui.setNext(.pref_height, .px(30, 1));
        _ = try ui.setNext(.text_padding, 4);
        _ = try ui.buildBoxFromString(flag.draw_text, "ui_core, painted##label");
        _ = try ui.spacer(.px(8, 1));
        sigs[0] = try button(ui, "Hovered button");
        _ = try ui.spacer(.px(8, 1));
        sigs[1] = try button(ui, "Plain button with a long caption");
        _ = ui.columnEnd();
        try h.end();
    }
    try testing.expect(sigs[0].hovering() and !sigs[1].hovering());
    try harness.expectRect(.{ 20, 50, 180, 82 }, sigs[0].box);
    try harness.expectRect(.{ 20, 90, 180, 122 }, sigs[1].box);

    const d = try drawFrame(arena, &h.state);
    // the hovered button is lighter than the other
    try testing.expect(d.px(100, 54).b > d.px(100, 94).b);
    // right of the plain button, below the hot one's shadow: the long caption is cut short
    const bg = d.px(300, 100);
    for (98..123) |y| for (183..240) |x| {
        try testing.expect(d.px(@intCast(x), @intCast(y)).equals(bg));
    };

    const png = try rgl.codecs.png.encode(arena, &d.surface.impl.sw.target);
    const dir = std.Io.Dir.cwd();
    try dir.createDirPath(testing.io, ".zig-cache/tmp");
    try dir.writeFile(testing.io, .{ .sub_path = ".zig-cache/tmp/riptide-ui-paint.png", .data = png });
}
