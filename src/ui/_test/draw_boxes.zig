//! Test helper: a minimal stand-in for the debugger's own drawing of the
//! box tree, which the reference's `ui` layer leaves to its caller:
//! backgrounds, a hot highlight, text, custom drawing, then borders and
//! sides, in tree order, clipped by the boxes that clip. Writes a surface
//! to a PNG to look at.

const std = @import("std");
const rstd = @import("rstd");
const core = @import("../core/__root__.zig");

const rgl = rstd.rgl;
const draw = rgl.drawlist;
const font = rgl.font.cache;
const flag = core.box_flag;
const Allocator = std.mem.Allocator;
const Box = core.Box;
const RGBAf32 = core.RGBAf32;
const State = core.State;

const hot_overlay: RGBAf32 = .{ .r = 1, .g = 1, .b = 1, .a = 0.3 };

/// Every box under `root` into `bucket`.
pub fn drawBoxes(arena: Allocator, ui: *State, cache: *font.Cache, root: *Box, bucket: *draw.Bucket) !void {
    var it: ?*Box = root;
    while (it) |box| : (it = box.recDfPre(root).next) {
        // within the ancestors that clip
        var clip: ?core.Bounds = null;
        var anc = box.parent;
        while (anc) |b| : (anc = b.parent) {
            if (b.has(flag.clip)) clip = if (clip) |c| c.intersect(b.rect) else b.rect;
        }
        _ = try bucket.pushClip(arena, clip);
        defer _ = bucket.popClip();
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
        if (box.custom_draw) |cd| try cd.func(box, bucket, arena, cd.user_data);
        if (box.has(flag.draw_border)) {
            var color = box.border_color;
            // brighter while hot
            color.r += (1 - color.r) * 0.5 * box.hot_t;
            color.g += (1 - color.g) * 0.5 * box.hot_t;
            color.b += (1 - color.b) * 0.5 * box.hot_t;
            const inst = try bucket.rect(arena, box.rect, color, 0, 1, 1);
            inst.corner_radii = box.corner_radii;
        }
        const r = box.rect;
        if (box.has(flag.draw_side_left)) _ = try bucket.rect(arena, .{ .min = r.min, .max = .{ .x = r.min.x + 1, .y = r.max.y } }, box.border_color, 0, 0, 0);
        if (box.has(flag.draw_side_bottom)) _ = try bucket.rect(arena, .{ .min = .{ .x = r.min.x, .y = r.max.y - 1 }, .max = r.max }, box.border_color, 0, 0, 0);
    }
}

/// The software surface as a PNG at `path`, under the working directory.
pub fn writePng(arena: Allocator, surface: *const rgl.Surface, path: []const u8) !void {
    const png = try rgl.codecs.png.encode(arena, &surface.impl.sw.target);
    const dir = std.Io.Dir.cwd();
    try dir.createDirPath(std.testing.io, ".zig-cache/tmp");
    try dir.writeFile(std.testing.io, .{ .sub_path = path, .data = png });
}
