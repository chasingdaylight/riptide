//! Tests: the stacks, tags and theme colors, and the box cache across
//! frames.

const std = @import("std");
const core = @import("../__root__.zig");
const harness = @import("harness.zig");

const testing = std.testing;
const flag = core.box_flag;
const Harness = harness.Harness;
const Size = core.Size;

test "core: stacks push, pop and give their defaults" {
    var h: Harness = .init(null);
    defer h.deinit();
    const ui = try h.begin();

    try testing.expectEqual(Size.px(250, 1), ui.top(.pref_width));
    try testing.expectEqual(@as(f32, 24), ui.top(.font_size));
    try testing.expectEqual(core.FocusKind.none, ui.top(.focus_hot));
    try testing.expect(ui.top(.text_raster_flags).hinted);

    try testing.expectEqual(@as(f32, 24), try ui.push(.font_size, 11));
    try testing.expectEqual(@as(f32, 11), try ui.push(.font_size, 14));
    try testing.expectEqual(@as(f32, 14), ui.top(.font_size));
    try testing.expectEqual(@as(f32, 11), ui.bottom(.font_size));
    try testing.expectEqual(@as(f32, 14), ui.pop(.font_size));
    try testing.expectEqual(@as(f32, 11), ui.pop(.font_size));
    // a pop without a push gives the default, as the reference
    try testing.expectEqual(@as(f32, 24), ui.pop(.font_size));

    // a value set for the next box is gone after it
    _ = try ui.push(.pref_width, .px(40, 1));
    _ = try ui.setNext(.pref_width, .px(10, 1));
    const a = try ui.buildBoxFromString(0, "a");
    const b = try ui.buildBoxFromString(0, "b");
    try testing.expectEqual(@as(f32, 10), a.pref_size[0].?.value);
    try testing.expectEqual(@as(f32, 40), b.pref_size[0].?.value);
    _ = ui.pop(.pref_width);

    // fixed positions and sizes float the box and fix its size
    _ = try ui.setNext(.fixed_x, 5);
    _ = try ui.setNext(.fixed_height, 12);
    const c = try ui.buildBoxFromString(0, "c");
    try testing.expect(c.has(flag.floating_x) and !c.has(flag.floating_y));
    try testing.expect(c.has(flag.fixed_height));
    try testing.expectEqual(@as(?Size, null), c.pref_size[1]);
    try testing.expectEqual(@as(f32, 12), c.fixed_size.y);
    const d = try ui.buildBoxFromString(0, "d");
    try testing.expect(!d.has(flag.floating_x) and !d.has(flag.fixed_height));

    // flags pushed are added, omitted flags taken away
    _ = try ui.push(.flags, flag.clip | flag.draw_border);
    _ = try ui.setNext(.omit_flags, flag.draw_border);
    const e = try ui.buildBoxFromString(flag.mouse_clickable, "e");
    try testing.expectEqual(flag.clip | flag.mouse_clickable, e.flags);
    _ = ui.pop(.flags);
    try h.end();

    // a new build starts from the defaults
    const ui2 = try h.begin();
    try testing.expectEqual(Size.px(250, 1), ui2.top(.pref_width));
    try testing.expectEqual(@as(?*core.Box, ui2.root), ui2.top(.parent));
    try h.end();
}

test "core: rects, pref sizes and corner radii over several stacks" {
    var h: Harness = .init(null);
    defer h.deinit();
    const ui = try h.begin();
    _ = try ui.pushRect(.{ .min = .{ .x = 10, .y = 20 }, .max = .{ .x = 110, .y = 70 } });
    try ui.pushCornerRadius(4);
    _ = try ui.pushPrefSize(.y, .px(8, 1));
    try testing.expectEqual(@as(f32, 8), ui.topPxHeight());
    const box = try ui.buildBoxFromString(0, "r");
    try testing.expectEqual([4]f32{ 4, 4, 4, 4 }, box.corner_radii);
    try testing.expectEqual(@as(f32, 100), box.fixed_size.x);
    try testing.expectEqual(@as(f32, 20), box.fixed_position.y);
    _ = ui.popPrefSize(.y);
    ui.popCornerRadius();
    const r = ui.popRect();
    try testing.expectEqual(@as(f32, 110), r.max.x);
    // the pref height on the stack is the default 30
    try testing.expectEqual(@as(f32, 30), ui.topPxHeight());
    try testing.expectEqual(@as(f32, 48), ui.em(2, 1).value);
    try h.end();
}

test "core: tags make keys, and theme colors match the most tags" {
    var h: Harness = .init(null);
    defer h.deinit();
    const red: core.RGBAf32 = .{ .r = 1, .g = 0, .b = 0, .a = 1 };
    const gray: core.RGBAf32 = .{ .r = 0.5, .g = 0.5, .b = 0.5, .a = 1 };
    const white: core.RGBAf32 = .{ .r = 1, .g = 1, .b = 1, .a = 1 };
    h.theme = .{ .patterns = &.{
        .{ .tags = &.{"background"}, .linear = gray },
        .{ .tags = &.{ "button", "background" }, .linear = red },
        .{ .tags = &.{"text"}, .linear = white },
    } };
    const ui = try h.begin();

    try testing.expect(ui.topTagsKey().isZero());
    _ = try ui.pushTag("menu");
    _ = try ui.pushTag("button");
    const k = ui.topTagsKey();
    try testing.expect(k.eql(core.Key.fromString(core.Key.fromString(.zero, "menu"), "button")));
    const button = try ui.buildBoxFromString(flag.draw_background | flag.draw_text, "OK");
    try testing.expect(button.tags_key.eql(k));
    try testing.expectEqual(red, button.background_color);
    try testing.expectEqual(white, button.text_color);
    _ = ui.popTag();
    const plain = try ui.buildBoxFromString(flag.draw_background, "panel");
    try testing.expectEqual(gray, plain.background_color);
    // "." starts the tags over
    _ = try ui.pushTag(".");
    try testing.expect(ui.topTagsKey().isZero());
    _ = ui.popTag();
    _ = ui.popTag();
    try testing.expect(ui.topTagsKey().isZero());
    // a color pushed beats the theme
    _ = try ui.setNext(.background_color, white);
    try testing.expectEqual(white, (try ui.buildBoxFromString(flag.draw_background, "w")).background_color);
    // no pattern with the name: clear
    try testing.expectEqual(core.RGBAf32.blank, try ui.colorFromName("border"));
    try h.end();
}

test "core: a box keeps its identity across frames; one not built is dropped" {
    var h: Harness = .init(null);
    defer h.deinit();

    var ui = try h.begin();
    const a1 = try ui.buildBoxFromString(0, "a");
    const b1 = try ui.buildBoxFromString(0, "b");
    a1.hot_t = 0.25;
    const a_key = a1.key;
    const b_key = b1.key;
    try testing.expectEqual(b1, ui.boxFromKey(b_key).?);
    try h.end();

    ui = try h.begin();
    const a2 = try ui.buildBoxFromString(0, "a");
    try testing.expectEqual(a1, a2);
    try testing.expect(a2.hot_t != 0);
    try testing.expectEqual(@as(u64, 0), a2.first_touched_build_index);
    try testing.expectEqual(@as(u64, 1), a2.last_touched_build_index);
    // b is still in the cache until the build ends
    try testing.expect(ui.boxFromKey(b_key) != null);
    try h.end();
    try testing.expectEqual(@as(?*core.Box, null), ui.boxFromKey(b_key));
    try testing.expect(ui.boxFromKey(a_key) != null);

    // a key built twice in a frame: the second box has no identity
    ui = try h.begin();
    const a3 = try ui.buildBoxFromString(0, "a");
    const dup = try ui.buildBoxFromString(0, "a");
    try testing.expectEqual(a1, a3);
    try testing.expect(dup != a3 and dup.key.isZero());
    // keys under a keyed parent are seeded by it
    _ = try ui.push(.parent, a3);
    const child = try ui.buildBoxFromString(0, "c");
    _ = ui.pop(.parent);
    try testing.expect(child.key.eql(core.Key.fromString(a3.key, "c")));
    try testing.expectEqual(a3, child.parent.?);
    try testing.expectEqual(child, a3.first.?);
    try h.end();
}

test "core: the display string drops what follows ##" {
    var h: Harness = .init(null);
    defer h.deinit();
    const ui = try h.begin();
    const box = try ui.buildBoxFromString(flag.draw_text, "Save##menu");
    try testing.expectEqualStrings("Save##menu", box.string);
    try testing.expectEqualStrings("Save", box.displayString());
    try testing.expect(box.has(flag.has_display_string));
    try h.end();
}
