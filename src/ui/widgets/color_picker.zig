//! Color pickers: a square of saturation across and value down for one
//! hue, a bar of hues, and a bar of alpha. Each is dragged to pick, shows
//! the color in a tooltip (alpha excepted), and cancel puts back the value
//! it had when the drag began.
//!
//! After `UI_SatValDrawData`, `ui_sat_val_picker_draw`, `ui_sat_val_picker`,
//! `UI_HueDrawData`, `ui_hue_picker_draw`, `ui_hue_picker`,
//! `UI_AlphaDrawData`, `ui_alpha_picker_draw` and `ui_alpha_picker`
//! (`src/ui/ui_basic_widgets.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const rgl = @import("rstd").rgl;
const color_tooltip = @import("color_tooltip.zig");
const core = @import("../core/__root__.zig");
const hsv = @import("hsv.zig");

const Allocator = std.mem.Allocator;
const Bounds = core.Bounds;
const Box = core.Box;
const Bucket = rgl.drawlist.Bucket;
const Corner = rgl.rect.Corner;
const PointF32 = core.PointF32;
const RGBAf32 = core.RGBAf32;
const Signal = core.Signal;
const State = core.State;
const flag = core.box_flag;
const fnt = rgl.font.cache;
const srgb = rgl.color.SrgbStd.gamma_law;

const white: RGBAf32 = .{ .r = 1, .g = 1, .b = 1, .a = 1 };
const black: RGBAf32 = .{ .r = 0, .g = 0, .b = 0, .a = 1 };

/// What the pickers draw with (`UI_SatValDrawData` and the others).
const DrawData = struct {
    hue: f32 = 0,
    sat: f32 = 0,
    val: f32 = 0,
    alpha: f32 = 0,
};

fn data(user_data: ?*anyopaque) ?*const DrawData {
    return @ptrCast(@alignCast(user_data orelse return null));
}

fn setColors(inst: *rgl.rect.Instance, corners: []const Corner, c: RGBAf32) void {
    for (corners) |k| inst.colors[@backingInt(k)] = c;
}

/// `ui_sat_val_picker_draw`
fn drawSatVal(box: *Box, bucket: *Bucket, arena: Allocator, user_data: ?*anyopaque) fnt.Error!void {
    const d = data(user_data) orelse return;
    var hue = hsv.rgbaFromHsva(d.hue, 1, 1, 1).toLinear(srgb);
    // a pixel inside the box (`pad_2f32` by -1)
    const r: Bounds = .{ .min = box.rect.min.add(.{ .x = 1, .y = 1 }), .max = box.rect.max.sub(.{ .x = 1, .y = 1 }) };
    _ = try bucket.rect(arena, r, hue, 4, 0, 1);
    // white from the left, then black from the bottom, three times as the reference
    hue.a = 0;
    setColors(try bucket.rect(arena, r, hue, 4, 0, 1), &.{ .top_left, .bottom_left }, white);
    const bottom: [2]Corner = .{ .bottom_left, .bottom_right };
    for ([_]f32{ 1, 1, 0.2 }) |a| {
        var shade = black;
        shade.a = a;
        setColors(try bucket.rect(arena, r, .blank, 4, 0, 1), &bottom, shade);
    }
    const dim = box.rect.size();
    const center: PointF32 = .{ .x = box.rect.min.x + d.sat * dim.x, .y = box.rect.min.y + (1 - d.val) * dim.y };
    const half = box.font_size * (0.5 + box.active_t * 0.2);
    const ring: Bounds = .{ .min = center.sub(.{ .x = half, .y = half }), .max = center.add(.{ .x = half, .y = half }) };
    _ = try bucket.rect(arena, ring, white, half / 2, 2, 1);
}

/// The box less 30 percent of its width at each side.
fn narrowed(rect: Bounds) Bounds {
    const c = rect.center();
    var r = rect;
    r.min.x += (c.x - r.min.x) * 0.3;
    r.max.x += (c.x - r.max.x) * 0.3;
    return r;
}

/// A bar's indicator, at `frac` of the way down.
fn drawBarIndicator(box: *const Box, bucket: *Bucket, arena: Allocator, frac: f32) fnt.Error!void {
    const dim = box.rect.size();
    const center: PointF32 = .{ .x = (box.rect.min.x + box.rect.max.x) / 2, .y = box.rect.min.y + frac * dim.y };
    const half_x = dim.x * (0.52 + 0.02 * box.active_t);
    const half_y = box.font_size * (0.5 + 0.1 * box.active_t);
    const r: Bounds = .{ .min = center.sub(.{ .x = half_x, .y = half_y }), .max = center.add(.{ .x = half_x, .y = half_y }) };
    _ = try bucket.rect(arena, r, white, 1, 2, 1);
}

/// `ui_hue_picker_draw`: six gradients down, red at the top and bottom.
fn drawHue(box: *Box, bucket: *Bucket, arena: Allocator, user_data: ?*anyopaque) fnt.Error!void {
    const d = data(user_data) orelse return;
    const segment = @floor(box.rect.size().y / 6);
    const cycle = narrowed(box.rect);
    var r: Bounds = .{ .min = cycle.min, .max = .{ .x = cycle.max.x, .y = cycle.min.y + segment } };
    for (0..6) |seg| {
        const h0: f32 = @as(f32, @floatFromInt(seg)) / 6;
        const h1: f32 = @as(f32, @floatFromInt(seg + 1)) / 6;
        const inst = try bucket.rect(arena, r, .blank, 0, 0, 0);
        setColors(inst, &.{ .top_left, .top_right }, hsv.rgbaFromHsva(h0, 1, 1, 1).toLinear(srgb));
        setColors(inst, &.{ .bottom_left, .bottom_right }, hsv.rgbaFromHsva(h1, 1, 1, 1).toLinear(srgb));
        r = r.shift(.{ .x = 0, .y = segment });
    }
    try drawBarIndicator(box, bucket, arena, d.hue);
}

/// `ui_alpha_picker_draw`: white at the top to clear at the bottom.
fn drawAlpha(box: *Box, bucket: *Bucket, arena: Allocator, user_data: ?*anyopaque) fnt.Error!void {
    const d = data(user_data) orelse return;
    setColors(try bucket.rect(arena, narrowed(box.rect), .blank, 0, 0, 0), &.{ .top_left, .top_right }, white);
    try drawBarIndicator(box, bucket, arena, 1 - d.alpha);
}

/// A clickable box keyed by `string` with a hand cursor, drawn by `draw`;
/// its draw data, to fill once the picker's values are known.
fn pickerBox(ui: *State, string: []const u8, draw: Box.CustomDrawFn) fnt.Error!struct { sig: Signal, data: *DrawData } {
    _ = try ui.setNext(.hover_cursor, .hand_point);
    const box = try ui.buildBoxFromString(flag.clickable, string);
    const d = try ui.buildArena().create(DrawData);
    d.* = .{};
    ui.equipCustomDraw(box, draw, d);
    return .{ .sig = ui.signalFromBox(box), .data = d };
}

/// The mouse's place in the box on `axis`, from 0 to 1.
fn fraction(ui: *const State, box: *const Box, axis: core.Axis2) f32 {
    const off = core.axisComponent(ui.mouse.sub(box.rect.min), axis);
    return core.clamp(0, off / core.axisComponent(box.rect.size(), axis), 1);
}

/// Keeps `value` when a drag is pressed; puts it back, and ends the drag,
/// on cancel.
fn keepOrCancel(ui: *State, comptime T: type, value: *T, pressed: bool) Allocator.Error!void {
    if (pressed) try ui.storeDragData(std.mem.asBytes(value));
    if (ui.slotPress(.cancel)) {
        value.* = std.mem.bytesToValue(T, (try ui.dragData(@sizeOf(T)))[0..@sizeOf(T)]);
        ui.killAction();
    }
}

/// Saturation and value for `hue`, picked by dragging (`ui_sat_val_picker`).
/// As the reference, what cancel puts back is the value picked by the
/// press, not the one before it.
pub fn satValPicker(ui: *State, hue: f32, sat: *f32, val: *f32, string: []const u8) fnt.Error!Signal {
    const p = try pickerBox(ui, string, drawSatVal);
    if (p.sig.dragging()) {
        sat.* = fraction(ui, p.sig.box, .x);
        val.* = 1 - fraction(ui, p.sig.box, .y);
        try color_tooltip.colorTooltip(ui, hue, sat.*, val.*, null);
        var sv: [2]f32 = .{ sat.*, val.* };
        try keepOrCancel(ui, [2]f32, &sv, p.sig.pressed());
        sat.* = sv[0];
        val.* = sv[1];
    }
    p.data.* = .{ .hue = hue, .sat = sat.*, .val = val.* };
    return p.sig;
}

/// A hue, from the top of the bar, picked by dragging (`ui_hue_picker`).
/// Cancel puts back the hue picked by the press.
pub fn huePicker(ui: *State, hue: *f32, sat: f32, val: f32, string: []const u8) fnt.Error!Signal {
    const p = try pickerBox(ui, string, drawHue);
    if (p.sig.dragging()) {
        hue.* = fraction(ui, p.sig.box, .y);
        try color_tooltip.colorTooltip(ui, hue.*, sat, val, null);
        try keepOrCancel(ui, f32, hue, p.sig.pressed());
    }
    p.data.* = .{ .hue = hue.*, .sat = sat, .val = val };
    return p.sig;
}

/// An alpha, 1 at the top of the bar, picked by dragging
/// (`ui_alpha_picker`). Cancel puts back the alpha picked by the press.
pub fn alphaPicker(ui: *State, alpha: *f32, string: []const u8) fnt.Error!Signal {
    const p = try pickerBox(ui, string, drawAlpha);
    if (p.sig.dragging()) {
        alpha.* = 1 - fraction(ui, p.sig.box, .y);
        try keepOrCancel(ui, f32, alpha, p.sig.pressed());
    }
    p.data.* = .{ .alpha = alpha.* };
    return p.sig;
}
