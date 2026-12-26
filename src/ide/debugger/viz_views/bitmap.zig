//! The `bitmap` view: `w` by `h` pixels of a format from where a value
//! points, on a canvas with a grid, dragged to pan, scrolled to zoom about
//! the mouse, a double click putting it back; the pixel under the mouse is
//! outlined and its color shown in a tooltip. Ported from
//! `RD_VIEW_UI_FUNCTION_DEF(bitmap)` and `rd_bitmap_view_canvas_box_draw`
//! (`src/raddbg/raddbg_views.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools; without its texture cache and
//! loading overlay: the pixels are read each frame.

const std = @import("std");
const rgl = @import("rstd").rgl;
const eval = @import("../../../debug/eval/__root__.zig");
const ui = @import("../../../ui/__root__.zig");
const lens_args = @import("lens_args.zig");
const pixels = @import("pixels.zig");

const Allocator = std.mem.Allocator;
const core = eval.core;
const Bounds = ui.core.Bounds;
const Box = ui.core.Box;
const PointF32 = ui.core.PointF32;
const RGBAf32 = ui.core.RGBAf32;
const State = ui.core.State;
const flag = ui.core.box_flag;
const widgets = ui.widgets;
const fnt = rgl.font.cache;

pub const name = "bitmap";

/// The most pixels a bitmap shows.
pub const max_pixels = 4096 * 4096;

/// What the view keeps between frames: its zoom, 0 to fit, and the
/// canvas point at its center.
pub const ViewState = struct {
    zoom: f32 = 0,
    x: f32 = 0,
    y: f32 = 0,
};

/// A bitmap as its lens gives it: where, how big, of what format.
pub const Params = struct {
    base: u64,
    w: u32,
    h: u32,
    format: pixels.Format,

    pub fn size(p: Params) u64 {
        return @as(u64, p.w) * p.h * p.format.bytesPerPixel();
    }
};

/// The bitmap of `e`, a `bitmap(...)` lens: `w` and `h` its first two
/// arguments or so named, `fmt` by name.
pub fn paramsOf(c: *eval.Ctx, e_in: core.Eval) core.Error!Params {
    var e = e_in;
    // a register's value is an address in the primary module
    if (e.space.eql(c.base.thread_reg_space)) {
        e = try eval.bundles.valueEvalFromEval(c, e);
        e.space = c.base.primary_module.space;
    }
    const lens = try lens_args.lensOf(c, e.irtree.type_key, name);
    var p: Params = .{ .base = 0, .w = 0, .h = 0, .format = .rgba8 };
    p.base = (try eval.bundles.rangeFromEval(c, e) orelse return p).min;
    if (lens) |l| {
        p.w = std.math.lossyCast(u32, try lens_args.u64Of(c, e, lens_args.argOf(l, "w", 0)));
        p.h = std.math.lossyCast(u32, try lens_args.u64Of(c, e, lens_args.argOf(l, "h", 1)));
        p.format = .fromName(lens_args.nameOf(lens_args.argOf(l, "fmt", null)));
    }
    if (@as(u64, p.w) * p.h > max_pixels) p.h = @intCast(max_pixels / @max(p.w, 1));
    return p;
}

/// The bitmap's bytes, in `a`; null where they cannot be read.
pub fn bytesOf(c: *eval.Ctx, a: Allocator, space: core.Space, p: Params) Allocator.Error!?[]const u8 {
    if (p.size() == 0) return null;
    const data = try a.alloc(u8, @intCast(p.size()));
    if (!c.spaceRead(space, data, null, .{ .min = p.base, .max = p.base +% p.size() })) return null;
    return data;
}

fn screenFromCanvas(center: PointF32, zoom: f32, rect: Bounds, cvs: PointF32) PointF32 {
    const mid = rect.center();
    return .{ .x = mid.x + (cvs.x - center.x) * zoom, .y = mid.y + (cvs.y - center.y) * zoom };
}

fn canvasFromScreen(center: PointF32, zoom: f32, rect: Bounds, scr: PointF32) PointF32 {
    const mid = rect.center();
    return .{ .x = (scr.x - mid.x) / zoom + center.x, .y = (scr.y - mid.y) / zoom + center.y };
}

const GridData = struct { center: PointF32, zoom: f32, color: RGBAf32 };

/// `rd_bitmap_view_canvas_box_draw`: lines every ten ems of the canvas.
fn drawGrid(box: *Box, bucket: *rgl.drawlist.Bucket, arena: Allocator, user_data: ?*anyopaque) fnt.Error!void {
    const d: *const GridData = @ptrCast(@alignCast(user_data orelse return));
    const r = box.rect;
    const lo = canvasFromScreen(d.center, d.zoom, r, r.min);
    const hi = canvasFromScreen(d.center, d.zoom, r, r.max);
    const cell = box.font_size * 10;
    const thick = @max(2, box.font_size * 0.1);
    if (cell <= 0) return;
    var x = lo.x - @mod(lo.x, cell);
    while (x < hi.x) : (x += cell) {
        const p = screenFromCanvas(d.center, d.zoom, r, .{ .x = x, .y = 0 });
        _ = try bucket.rect(arena, .{ .min = .{ .x = p.x - thick / 2, .y = r.min.y }, .max = .{ .x = p.x + thick / 2, .y = r.max.y } }, d.color, 0, 0, 1);
    }
    var y = lo.y - @mod(lo.y, cell);
    while (y < hi.y) : (y += cell) {
        const p = screenFromCanvas(d.center, d.zoom, r, .{ .x = 0, .y = y });
        _ = try bucket.rect(arena, .{ .min = .{ .x = r.min.x, .y = p.y - thick / 2 }, .max = .{ .x = r.max.x, .y = p.y + thick / 2 } }, d.color, 0, 0, 1);
    }
}

/// The view of `e` in the box it is built in, `size` big.
pub fn build(s: *State, c: *eval.Ctx, e: core.Eval, size: PointF32, st: *ViewState) ui.core.Error!void {
    const a = s.buildArena();
    const p = try paramsOf(c, e);
    const space = if (e.space.eql(c.base.thread_reg_space)) c.base.primary_module.space else e.space;
    const data = try bytesOf(c, a, space, p);
    const img = if (data) |d| try pixels.imageOf(a, p.format, p.w, p.h, d) else null;

    var zoom = st.zoom;
    var center: PointF32 = .{ .x = st.x, .y = st.y };
    if (zoom == 0) zoom = if (p.h != 0) size.y / @as(f32, @floatFromInt(p.h)) * 0.8 else 1;

    try s.setNextRect(.{ .max = size });
    const canvas = try s.buildBoxFromString(flag.clip | flag.clickable | flag.scroll, "bmp_canvas");
    const sig = s.signalFromBox(canvas);
    const rect = canvas.rect;
    if (sig.dragging()) {
        if (sig.pressed()) try s.storeDragData(std.mem.asBytes(&center));
        const start = std.mem.bytesToValue(PointF32, (try s.dragData(@sizeOf(PointF32)))[0..@sizeOf(PointF32)]);
        center = start.sub(s.dragDelta().scaled(1 / zoom));
    }
    if (sig.scroll.y != 0) {
        const new_zoom = std.math.clamp(zoom - zoom * @as(f32, @floatFromInt(sig.scroll.y)) / 10, 1.0 / 256.0, 256);
        const at = canvasFromScreen(center, zoom, rect, s.mouse);
        const after = screenFromCanvas(center, new_zoom, rect, at);
        center = center.add(after.sub(s.mouse).scaled(1 / new_zoom));
        zoom = new_zoom;
    }
    if (sig.doubleClicked()) {
        s.killAction();
        center = .zero;
        zoom = 1;
    }
    const grid = try a.create(GridData);
    {
        _ = try s.pushTag("weak");
        defer _ = s.popTag();
        grid.* = .{ .center = center, .zoom = zoom, .color = try s.colorFromName("text") };
    }
    s.equipCustomDraw(canvas, drawGrid, grid);

    // the image, centered on the canvas's origin
    const half: PointF32 = .{ .x = @as(f32, @floatFromInt(p.w)) / 2, .y = @as(f32, @floatFromInt(p.h)) / 2 };
    const img_cvs: Bounds = .{ .min = .{ .x = -half.x, .y = -half.y }, .max = half };
    const local: Bounds = .{ .max = size };
    const img_scr: Bounds = .{ .min = screenFromCanvas(center, zoom, local, img_cvs.min), .max = screenFromCanvas(center, zoom, local, img_cvs.max) };

    // the pixel under the mouse
    var mouse_px: ?[2]u32 = null;
    if (sig.hovering() and !sig.dragging()) {
        const m = canvasFromScreen(center, zoom, rect, s.mouse);
        if (img_cvs.contains(m)) {
            const px: [2]u32 = .{ @intFromFloat(m.x - img_cvs.min.x), @intFromFloat(m.y - img_cvs.min.y) };
            const bpp = p.format.bytesPerPixel();
            const off = (@as(u64, px[1]) * p.w + px[0]) * bpp;
            if (data) |d| if (off + bpp <= d.len) {
                mouse_px = px;
                const hsva = rgl.color.HSVAf32.fromRGBAf32(pixels.colorOf(p.format, d[@intCast(off)..][0..@intCast(bpp)]));
                try widgets.colorTooltip(s, hsva.h, hsva.s, hsva.v, hsva.a);
            };
        }
    }

    _ = try s.push(.parent, canvas);
    if (mouse_px) |m| {
        const fx: f32 = @floatFromInt(m[0]);
        const fy: f32 = @floatFromInt(m[1]);
        try s.setNextRect(.{
            .min = .{ .x = img_scr.min.x + fx * zoom, .y = img_scr.min.y + fy * zoom },
            .max = .{ .x = img_scr.min.x + (fx + 1) * zoom, .y = img_scr.min.y + (fy + 1) * zoom },
        });
        _ = try s.buildBoxFromString(flag.draw_border | flag.floating, "");
    }
    try s.setNextRect(img_scr);
    _ = try s.setNext(.flags, flag.draw_border | flag.draw_drop_shadow | flag.floating);
    const tex: ?*const rgl.RgbaImage = if (img) |i| blk: {
        const keep = try a.create(rgl.RgbaImage);
        keep.* = i;
        break :blk keep;
    } else null;
    _ = try widgets.image(s, tex, .nearest, .{ .max = .{ .x = half.x * 2, .y = half.y * 2 } }, .{ .r = 1, .g = 1, .b = 1, .a = 1 }, 0, "bmp_image");
    _ = s.pop(.parent);

    st.* = .{ .zoom = zoom, .x = center.x, .y = center.y };
}
