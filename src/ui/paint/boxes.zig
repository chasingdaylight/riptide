//! Drawing a built interface: the window's background and border, then
//! every box of the last build into a bucket, from what its flags ask:
//! drop shadows, blur, backgrounds with their hot and active effects,
//! text, clips, draw buckets and custom drawing, then on the way back up
//! borders, scroll fades, sides, focus and the disabled overlay.
//!
//! After the "draw UI" part of `rd_window_frame`
//! (`src/raddbg/raddbg_core.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools. The reference's developer drawing
//! (heatmap, text positions, focus debugging, the hover debug box) is left
//! out; its settings are `Settings`.

const std = @import("std");
const core = @import("../core/__root__.zig");
const rgl = @import("rstd").rgl;

const Allocator = std.mem.Allocator;
const Bounds = core.Bounds;
const Box = core.Box;
const Bucket = rgl.drawlist.Bucket;
const Instance = rgl.rect.Instance;
const Key = core.Key;
const RGBAf32 = core.RGBAf32;
const State = core.State;
const Transform = rgl.rect.Transform;
const flag = core.box_flag;
const fnt = rgl.font.cache;

/// The reference's appearance settings, at their defaults (`raddbg.mdesk`).
pub const Settings = struct {
    rounded_corner_amount: f32 = 1,
    background_blur: bool = true,
    opaque_backgrounds: bool = false,
    drop_shadows: bool = true,
};

const squish_epsilon: f32 = 0.001;
const border_softness: f32 = 1;
const clear: RGBAf32 = .{ .r = 0, .g = 0, .b = 0, .a = 0 };

/// What every box is drawn with.
const Ctx = struct {
    ui: *State,
    arena: Allocator,
    bucket: *Bucket,
    settings: Settings,
    window: Bounds,
    base_background: RGBAf32,
    drop_shadow: RGBAf32,
};

/// Draws the last build of `ui` into `bucket`, with `arena` the frame's.
/// Call after `endBuild`; nothing without a root.
pub fn drawUi(ui: *State, arena: Allocator, bucket: *Bucket, settings: Settings) fnt.Error!void {
    const window = ui.input.client_rect;
    const ctx: Ctx = .{
        .ui = ui,
        .arena = arena,
        .bucket = bucket,
        .settings = settings,
        .window = window,
        .base_background = try ui.colorFromName("background"),
        .drop_shadow = try ui.colorFromName("drop_shadow"),
    };
    _ = try bucket.rect(arena, window, ctx.base_background, 0, 0, 0);
    _ = try bucket.rect(arena, window, try ui.colorFromName("border"), 0, 1, border_softness * 0.5);

    const root = ui.rootBox() orelse return;
    var it: ?*Box = root;
    while (it) |box| {
        const rec = box.recDfPost(root);
        try drawBox(ctx, box);
        // the walk stops below the root, which the reference's goes past:
        // at the end, everything up the chain is popped
        var b: ?*Box = box;
        var pop_idx: i32 = 0;
        while (b) |bb| : (b = bb.parent) {
            if (rec.next != null and pop_idx > rec.pop_count) break;
            pop_idx += 1;
            if (bb == box and rec.push_count != 0) continue;
            try popBox(ctx, bb);
        }
        it = rec.next;
    }
}

fn radii(ctx: Ctx, box: *const Box) [4]f32 {
    var r = box.corner_radii;
    for (&r) |*v| v.* *= ctx.settings.rounded_corner_amount;
    return r;
}

fn pad(r: Bounds, by: f32) Bounds {
    return .{ .min = .{ .x = r.min.x - by, .y = r.min.y - by }, .max = .{ .x = r.max.x + by, .y = r.max.y + by } };
}

fn rect(ctx: Ctx, dst: Bounds, color: RGBAf32, corner_radius: f32, border: f32, softness: f32) Allocator.Error!*Instance {
    return ctx.bucket.rect(ctx.arena, dst, color, corner_radius, border, softness);
}

fn withAlpha(c: RGBAf32, a: f32) RGBAf32 {
    var out = c;
    out.a = a;
    return out;
}

/// What is drawn of a box before its children, and the stacks it pushes.
fn drawBox(ctx: Ctx, box: *Box) fnt.Error!void {
    const ui = ctx.ui;
    const corner_radii = radii(ctx, box);

    if (box.transparency != 0) _ = try ctx.bucket.pushTransparency(ctx.arena, box.transparency);
    if (box.squish > squish_epsilon) {
        // scaled about the top center, or about a point an eighth of its
        // height above it when not anchored
        const size = box.rect.size();
        const anchor_x: f32 = if (box.has(flag.squish_anchored)) size.x / 2 else 0;
        const anchor_y: f32 = if (box.has(flag.squish_anchored)) 0 else -size.y / 8;
        const cx = box.rect.min.x + size.x / 2 - anchor_x;
        const cy = box.rect.min.y - anchor_y;
        const k = 1 - box.squish;
        const xform: Transform = .{ .{ k, 0, cx * (1 - k) }, .{ 0, k, cy * (1 - k) }, .{ 0, 0, 1 } };
        _ = try ctx.bucket.pushXform(ctx.arena, xform);
        _ = try ctx.bucket.pushFilter(ctx.arena, .bilinear);
    }

    if (ctx.settings.drop_shadows and box.has(flag.draw_drop_shadow)) {
        const inst = try rect(ctx, pad(box.rect, 8).shift(.{ .x = 4, .y = 4 }), ctx.drop_shadow, 0.8, 0, 8);
        inst.corner_radii = corner_radii;
    }
    if (ctx.settings.background_blur and box.has(flag.draw_background_blur)) {
        const params = try ctx.bucket.blur(ctx.arena, pad(box.rect, 1), box.blur_size * (1 - box.transparency), 0);
        params.corner_radii = corner_radii;
    }

    const active_t = if (box.has(flag.draw_active_effects)) box.active_t else 0;
    const t = box.hot_t * (1 - active_t);
    var background = box.background_color;
    if (ctx.settings.opaque_backgrounds and box.has(flag.floating) and box.has(flag.draw_drop_shadow)) background.a = 1;

    if (box.has(flag.draw_background)) try drawBackground(ctx, box, background, t, corner_radii);

    if (box.has(flag.draw_text)) if (ui.font_cache) |cache| {
        const p = ui.textPosition(box);
        var max_x: f32 = 100000;
        var ellipses: fnt.Run = .{};
        if (!box.has(flag.disable_text_trunc)) {
            var font = box.font;
            var size = box.font_size;
            var flags = box.text_raster_flags;
            const strs = box.display_fstrs.items.items;
            if (strs.len > 0) {
                const last = strs[strs.len - 1].params;
                font = last.font;
                size = last.size;
                flags = last.raster_flags;
            }
            max_x = box.rect.max.x - p.x;
            if (font) |f| ellipses = try cache.runFromString(f, size, 0, box.tab_size, flags, "...");
        }
        if (box.has(flag.has_fuzzy_match_ranges)) {
            _ = try ui.pushTag("match");
            defer _ = ui.popTag();
            const color = try ui.colorFromTagsKeyName(ui.topTagsKey(), "background");
            try ctx.bucket.truncatedFancyRunFuzzyMatches(ctx.arena, p, &box.display_fruns, max_x, box.fuzzy_match_ranges, color);
        }
        try ctx.bucket.truncatedFancyRunList(ctx.arena, p, &box.display_fruns, max_x, ellipses);
    };

    if (box.has(flag.clip)) {
        var new_clip = pad(box.rect, -1);
        if (ctx.bucket.topClip()) |top| new_clip = new_clip.intersect(top);
        _ = try ctx.bucket.pushClip(ctx.arena, new_clip);
    }
    if (box.has(flag.draw_bucket)) if (box.draw_bucket) |sub| {
        const d = box.position_delta;
        _ = try ctx.bucket.pushXform(ctx.arena, .{ .{ 1, 0, d.x }, .{ 0, 1, d.y }, .{ 0, 0, 1 } });
        defer _ = ctx.bucket.popXform();
        try ctx.bucket.subBucket(ctx.arena, sub);
    };
    if (box.custom_draw) |cd| try cd.func(box, ctx.bucket, ctx.arena, cd.user_data);
}

/// The background, within the visual margin, with a shadow and a brighter
/// fill while hot and an inset shadow while active.
fn drawBackground(ctx: Ctx, box: *Box, background: RGBAf32, t: f32, corner_radii: [4]f32) fnt.Error!void {
    const ui = ctx.ui;
    const m = box.visual_margin;
    const bg: Bounds = .{
        .min = .{ .x = box.rect.min.x + m.x, .y = box.rect.min.y + m.y },
        .max = .{ .x = box.rect.max.x - m.x, .y = box.rect.max.y - m.y },
    };
    if (box.has(flag.draw_hot_effects)) {
        _ = try rect(ctx, pad(bg, 8).shift(.{ .x = 4, .y = 4 }), withAlpha(ctx.drop_shadow, ctx.drop_shadow.a * t * background.a), 0.8, 0, 8);
    }
    const inst = try rect(ctx, pad(bg, 1), background, 0, 0, border_softness);
    inst.corner_radii = corner_radii;

    if (box.has(flag.draw_hot_effects)) {
        const is_hot = !box.key.isZero() and box.key.eql(ui.hotKey());
        if (is_hot) {
            const hover = try ui.colorFromTagsKeyName(box.tags_key, "hover");
            const brighten = try rect(ctx, pad(bg, 1), withAlpha(hover, hover.a * 0.015), 0, 0, border_softness);
            brighten.corner_radii = corner_radii;
        }
    }

    if (box.has(flag.draw_active_effects)) {
        const shadow = withAlpha(ctx.drop_shadow, ctx.drop_shadow.a * 0.5 * box.active_t);
        const size = bg.size();
        const sx = std.math.clamp(size.x * 0.6 * box.active_t, 0, box.font_size * 2);
        const sy = std.math.clamp(size.y * 0.6 * box.active_t, 0, box.font_size * 2);
        const light: RGBAf32 = .{ .r = 1, .g = 1, .b = 1, .a = 0.08 * box.active_t };
        // top to bottom dark, bottom to top light, then dark from the sides
        const parts = [_]struct { r: Bounds, colors: [4]RGBAf32 }{
            .{ .r = .{ .min = bg.min, .max = .{ .x = bg.max.x, .y = bg.min.y + sy } }, .colors = .{ shadow, clear, shadow, clear } },
            .{ .r = .{ .min = .{ .x = bg.min.x, .y = bg.max.y - sy }, .max = bg.max }, .colors = .{ clear, light, clear, light } },
            .{ .r = .{ .min = bg.min, .max = .{ .x = bg.min.x + sx, .y = bg.max.y } }, .colors = .{ shadow, shadow, clear, clear } },
            .{ .r = .{ .min = .{ .x = bg.max.x - sx, .y = bg.min.y }, .max = bg.max }, .colors = .{ clear, clear, shadow, shadow } },
        };
        for (parts) |part| {
            const i = try rect(ctx, part.r, clear, 0, 0, 1);
            i.colors = part.colors;
            i.corner_radii = corner_radii;
        }
    }
}

/// What is drawn of a box after its children, and the stacks it pops.
fn popBox(ctx: Ctx, b: *Box) fnt.Error!void {
    const ui = ctx.ui;
    if (b.has(flag.clip)) _ = ctx.bucket.popClip();
    const corner_radii = radii(ctx, b);

    if (b.has(flag.draw_border)) {
        const m = b.visual_margin;
        const r: Bounds = .{
            .min = .{ .x = b.rect.min.x - 1 + m.x, .y = b.rect.min.y - 1 + m.y },
            .max = .{ .x = b.rect.max.x + 1 - m.x, .y = b.rect.max.y + 1 - m.y },
        };
        const inst = try rect(ctx, r, b.border_color, 0, 1, border_softness);
        inst.corner_radii = corner_radii;
        if (b.has(flag.draw_hot_effects)) {
            var hover = try ui.colorFromTagsKeyName(b.tags_key, "hover");
            if (b.key.isZero() or !b.key.eql(ui.hotKey())) hover.a *= b.hot_t;
            hover.a *= 0.01;
            const h = try rect(ctx, r, hover, 0, 1, 1);
            h.corner_radii = corner_radii;
        }
    }

    const fades = flag.draw_fade_top | flag.draw_fade_bottom | flag.draw_fade_left | flag.draw_fade_right;
    if (b.has(fades)) try drawFades(ctx, b, corner_radii);

    if (b.has(flag.draw_side_top | flag.draw_side_bottom | flag.draw_side_left | flag.draw_side_right)) {
        const r = b.rect;
        const sides = [_]struct { f: core.BoxFlags, r: Bounds }{
            .{ .f = flag.draw_side_top, .r = .{ .min = r.min, .max = .{ .x = r.max.x, .y = r.min.y + 2 } } },
            .{ .f = flag.draw_side_bottom, .r = .{ .min = .{ .x = r.min.x, .y = r.max.y - 2 }, .max = r.max } },
            .{ .f = flag.draw_side_left, .r = .{ .min = r.min, .max = .{ .x = r.min.x + 2, .y = r.max.y } } },
            .{ .f = flag.draw_side_right, .r = .{ .min = .{ .x = r.max.x - 2, .y = r.min.y }, .max = r.max } },
        };
        for (sides) |s| if (b.has(s.f)) {
            _ = try rect(ctx, s.r, b.border_color, 0, 0, 0);
        };
    }

    if (b.has(flag.clickable) and !b.has(flag.disable_focus_overlay) and b.focus_hot_t > 0.01) {
        var color = try ui.colorFromTagsKeyExtras(b.tags_key, &.{ "focus", "overlay" });
        color.a *= b.focus_hot_t;
        const inst = try rect(ctx, b.rect, color, 0, 0, 0);
        inst.corner_radii = corner_radii;
    }
    if (b.has(flag.clickable) and !b.has(flag.disable_focus_border) and b.focus_active_t > 0.01) {
        var r = b.rect;
        if (b.has(flag.floating)) r = pad(r, 1).intersect(ctx.window);
        var color = try ui.colorFromTagsKeyExtras(b.tags_key, &.{ "focus", "border" });
        color.a *= b.focus_active_t;
        const inst = try rect(ctx, r, color, 0, 1, border_softness);
        inst.corner_radii = corner_radii;
    }
    if (b.disabled_t >= 0.005) {
        const inst = try rect(ctx, b.rect, withAlpha(ctx.base_background, b.disabled_t * 0.3), 0, 0, 1);
        inst.corner_radii = corner_radii;
    }

    if (b.squish > squish_epsilon) {
        _ = ctx.bucket.popXform();
        _ = ctx.bucket.popFilter();
    }
    if (b.transparency != 0) _ = ctx.bucket.popTransparency();
}

/// Shadows growing in from the edges the content scrolls past.
fn drawFades(ctx: Ctx, b: *Box, corner_radii: [4]f32) fnt.Error!void {
    const r = b.rect;
    const d = r.size();
    const fx = d.x * 0.05;
    const fy = d.y * 0.05;
    const Fade = struct { f: core.BoxFlags, name: []const u8 };
    const fades = [_]Fade{
        .{ .f = flag.draw_fade_top, .name = "fade_top" },
        .{ .f = flag.draw_fade_bottom, .name = "fade_bottom" },
        .{ .f = flag.draw_fade_left, .name = "fade_left" },
        .{ .f = flag.draw_fade_right, .name = "fade_right" },
    };
    for (fades, 0..) |fade, i| {
        if (!b.has(fade.f)) continue;
        const t = try ctx.ui.animate(Key.fromString(b.key, fade.name), 1, .{});
        const s = ctx.drop_shadow;
        // the shadow on the edge's corners, none on the far ones; the
        // reference's left fade reaches past the right edge
        const part: struct { r: Bounds, colors: [4]RGBAf32 } = switch (i) {
            0 => .{ .r = .{ .min = r.min, .max = .{ .x = r.max.x, .y = r.min.y + fy * t } }, .colors = .{ s, clear, s, clear } },
            1 => .{ .r = .{ .min = .{ .x = r.min.x, .y = r.max.y - fy * t }, .max = r.max }, .colors = .{ clear, s, clear, s } },
            2 => .{ .r = .{ .min = r.min, .max = .{ .x = r.max.x + fx * t, .y = r.max.y } }, .colors = .{ s, s, clear, clear } },
            else => .{ .r = .{ .min = .{ .x = r.max.x - fx * t, .y = r.min.y }, .max = r.max }, .colors = .{ clear, clear, s, s } },
        };
        const inst = try rect(ctx, part.r, s, 0, 0, 0);
        inst.corner_radii = corner_radii;
        inst.colors = part.colors;
    }
}
