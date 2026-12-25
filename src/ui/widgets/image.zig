//! An image: a box that draws part of a texture, tinted, and may blur what
//! is behind it.
//!
//! After `UI_ImageDrawData`, `ui_image_draw` and `ui_image`
//! (`src/ui/ui_basic_widgets.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools. The reference's texture handle is an
//! rgl image, its sample kind rgl's filter.

const std = @import("std");
const rgl = @import("rstd").rgl;
const core = @import("../core/__root__.zig");

const Allocator = std.mem.Allocator;
const Bounds = core.Bounds;
const Box = core.Box;
const Bucket = rgl.drawlist.Bucket;
const Filter = rgl.three.Filter;
const RGBAf32 = core.RGBAf32;
const RgbaImage = rgl.RgbaImage;
const Signal = core.Signal;
const State = core.State;
const fnt = rgl.font.cache;

const DrawData = struct {
    texture: ?*const RgbaImage,
    filter: Filter,
    region: Bounds,
    tint: RGBAf32,
    blur: f32,
};

/// `ui_image_draw`: a clear rectangle without a texture.
fn drawImage(box: *Box, bucket: *Bucket, arena: Allocator, user_data: ?*anyopaque) fnt.Error!void {
    const d: *const DrawData = @ptrCast(@alignCast(user_data orelse return));
    if (d.texture) |tex| {
        _ = try bucket.pushFilter(arena, d.filter);
        defer _ = bucket.popFilter();
        const inst = try bucket.img(arena, box.rect, d.region, tex, d.tint, 0, 0, 0);
        inst.corner_radii = box.corner_radii;
    } else {
        const inst = try bucket.rect(arena, box.rect, .blank, 0, 0, 1);
        inst.corner_radii = box.corner_radii;
    }
    if (d.blur > 0.01) {
        const b = try bucket.blur(arena, box.clippedRect(), d.blur, 0);
        b.corner_radii = box.corner_radii;
    }
}

/// The part `region` of `texture` (in its pixels), filling the box
/// (`ui_image`); `texture` must outlive the drawing of the frame.
pub fn image(ui: *State, texture: ?*const RgbaImage, filter: Filter, region: Bounds, tint: RGBAf32, blur: f32, string: []const u8) fnt.Error!Signal {
    const box = try ui.buildBoxFromString(0, string);
    const data = try ui.buildArena().create(DrawData);
    data.* = .{ .texture = texture, .filter = filter, .region = region, .tint = tint, .blur = blur };
    ui.equipCustomDraw(box, drawImage, data);
    return ui.signalFromBox(box);
}
