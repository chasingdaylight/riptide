//! The `color` view: a value's color, its saturation and value, hue and
//! alpha pickers, a swatch and its channels; a drag on a picker writes an
//! integer's new color to the debuggee. Ported from `rd_eval_color_from_eval`
//! and `RD_VIEW_UI_FUNCTION_DEF(color)` (`src/raddbg/raddbg_views.c`),
//! commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games
//! Tools.

// cspell:ignore abgr irtree

const std = @import("std");
const rgl = @import("rstd").rgl;
const eval = @import("../../../debug/eval/__root__.zig");
const ui = @import("../../../ui/__root__.zig");
const lens_args = @import("lens_args.zig");

const core = eval.core;
const ops = eval.types.ops;
const HSVAf32 = rgl.color.HSVAf32;
const RGBAf32 = rgl.color.RGBAf32;
const State = ui.core.State;
const flag = ui.core.box_flag;
const widgets = ui.widgets;
const srgb = rgl.color.SrgbStd.gamma_law;

pub const name = "color";

/// What the view keeps between frames (`RD_ColorViewState`).
pub const ViewState = struct {
    initialized: bool = false,
    start_rgba: u32 = 0,
    hsva: [4]f32 = .{ 0, 0, 0, 0 },
};

/// The four channels' expressions over an integer, from the high byte,
/// and over an array's first four elements.
const int_channels = [4][]const u8{
    "(float32)(($ & 0xff000000) >> 24) / 255.f",
    "(float32)(($ & 0x00ff0000) >> 16) / 255.f",
    "(float32)(($ & 0x0000ff00) >> 8) / 255.f",
    "(float32)(($ & 0x000000ff) >> 0) / 255.f",
};
const array_channels = [4][]const u8{ "(float32)($[0])", "(float32)($[1])", "(float32)($[2])", "(float32)($[3])" };

/// Which channel of the value each of red, green, blue and alpha is, by
/// the lens's format (`rgba` by default).
fn swizzleOf(format: []const u8) [4]usize {
    if (std.mem.eql(u8, format, "argb")) return .{ 1, 2, 3, 0 };
    if (std.mem.eql(u8, format, "bgra")) return .{ 2, 1, 0, 3 };
    if (std.mem.eql(u8, format, "abgr")) return .{ 3, 2, 1, 0 };
    return .{ 0, 1, 2, 3 };
}

/// `rd_eval_color_from_eval`: the color of an integer or of an array's
/// first four elements; black and clear for anything else.
pub fn colorOf(c: *eval.Ctx, e: core.Eval) core.Error!RGBAf32 {
    const t = try eval.types.cache.typeFromKey(c, try ops.unwrap(c, e.irtree.type_key, ops.Unwrap.all_decorative));
    const exprs: [4][]const u8 = switch (t.kind) {
        .u32, .s32, .u64, .s64 => int_channels,
        .array => array_channels,
        else => return .{ .r = 0, .g = 0, .b = 0, .a = 0 },
    };
    const lens = try lens_args.lensOf(c, e.irtree.type_key, name);
    const format = if (lens) |l| lens_args.nameOf(lens_args.argOf(l, "", 0)) else "";
    var v: [4]f32 = undefined;
    for (swizzleOf(format), &v) |channel, *out| {
        const ce = try eval.bundles.valueEvalFromEval(c, try eval.bundles.evalWrap(c, e, exprs[channel]));
        out.* = ce.value.float32;
    }
    return .{ .r = v[0], .g = v[1], .b = v[2], .a = v[3] };
}

fn byteOf(v: f32) u32 {
    return std.math.lossyCast(u8, v * 255);
}

/// `u32_from_rgba`: red in the high byte.
pub fn u32Of(rgba: RGBAf32) u32 {
    return byteOf(rgba.r) << 24 | byteOf(rgba.g) << 16 | byteOf(rgba.b) << 8 | byteOf(rgba.a);
}

fn hsvaOf(v: [4]f32) HSVAf32 {
    return .{ .h = v[0], .s = v[1], .v = v[2], .a = v[3] };
}

/// The view of `e` in the box it is built in, `size` big; the new value
/// of an integer whose color was dragged, as text to commit.
pub fn build(s: *State, c: *eval.Ctx, e: core.Eval, size: rgl.geometry.PointF32, st: *ViewState) ui.core.Error!?[]const u8 {
    const a = s.buildArena();
    const value_rgba = try colorOf(c, e);
    const value_u32 = u32Of(value_rgba);
    if (!st.initialized or value_u32 != st.start_rgba) {
        const hsva = HSVAf32.fromRGBAf32(value_rgba);
        st.* = .{ .initialized = true, .start_rgba = value_u32, .hsva = .{ hsva.h, hsva.s, hsva.v, hsva.a } };
    }
    var hsva = st.hsva;
    const rgba = hsvaOf(hsva).toRGBAf32();

    const fs = s.top(.font_size);
    var sv_dim = @min(size.x, size.y);
    sv_dim -= sv_dim * 0.4;
    sv_dim = @min(sv_dim, fs * 70);

    // centered both ways
    _ = try s.setNext(.pref_width, .pct(1, 1));
    _ = try s.setNext(.pref_height, .pct(1, 1));
    _ = try s.columnBegin();
    _ = try s.spacer(.pct(1, 0));
    _ = try s.setNext(.pref_width, .pct(1, 1));
    _ = try s.setNext(.pref_height, .childrenSum(1));
    _ = try s.rowBegin();
    _ = try s.spacer(.pct(1, 0));
    _ = try s.push(.pref_height, .px(sv_dim, 1));
    _ = try s.setNext(.pref_width, .px(sv_dim, 1));
    const sv_sig = try widgets.satValPicker(s, hsva[0], &hsva[1], &hsva[2], "sat_val_picker");
    _ = try s.spacer(s.em(1, 1));
    _ = try s.setNext(.pref_width, s.em(3, 1));
    const h_sig = try widgets.huePicker(s, &hsva[0], hsva[1], hsva[2], "hue_picker");
    _ = try s.spacer(s.em(1, 1));
    _ = try s.setNext(.pref_width, s.em(3, 1));
    const a_sig = try widgets.alphaPicker(s, &hsva[3], "alpha_picker");
    _ = try s.spacer(s.em(1, 1));
    _ = s.pop(.pref_height);
    try readout(s, a, rgba, hsvaOf(hsva));
    _ = try s.spacer(.pct(1, 0));
    _ = s.rowEnd();
    _ = try s.spacer(.pct(1, 0));
    _ = s.columnEnd();

    st.hsva = hsva;
    if (!(sv_sig.dragging() or h_sig.dragging() or a_sig.dragging())) return null;
    // the reference commits integers only
    const t = try eval.types.cache.typeFromKey(c, try ops.unwrap(c, e.irtree.type_key, ops.Unwrap.all_decorative));
    switch (t.kind) {
        .u32, .s32, .u64, .s64 => {},
        else => return null,
    }
    const new_u32 = u32Of(hsvaOf(hsva).toRGBAf32());
    st.start_rgba = new_u32;
    return try a.print("0x{x}", .{new_u32});
}

/// The swatch, and the channels by name.
fn readout(s: *State, a: std.mem.Allocator, rgba: RGBAf32, hsva: HSVAf32) ui.core.Error!void {
    _ = try s.setNext(.pref_width, .childrenSum(1));
    _ = try s.setNext(.pref_height, .childrenSum(1));
    _ = try s.columnBegin();
    defer _ = s.columnEnd();
    {
        _ = try s.push(.background_color, (RGBAf32{ .r = rgba.r, .g = rgba.g, .b = rgba.b, .a = 1 }).toLinear(srgb));
        defer _ = s.pop(.background_color);
        try s.pushCornerRadius(4);
        defer s.popCornerRadius();
        _ = try s.setNext(.pref_width, s.em(6, 1));
        _ = try s.setNext(.pref_height, s.em(6, 1));
        _ = try s.buildBoxFromString(flag.draw_border | flag.draw_background, "");
    }
    _ = try s.setNext(.pref_width, .px(0, 1));
    _ = try s.spacer(s.em(2, 1));
    _ = try s.setNext(.pref_width, .childrenSum(1));
    _ = try s.setNext(.pref_height, .childrenSum(1));
    _ = try s.rowBegin();
    defer _ = s.rowEnd();
    const names = [_][]const u8{ "Hex", "R", "G", "B", "H", "S", "V", "A" };
    const hex = try a.print("{x:0>8}", .{u32Of(rgba)});
    const values = [_]f32{ rgba.r, rgba.g, rgba.b, hsva.h, hsva.s, hsva.v, rgba.a };
    _ = try s.push(.pref_width, .textDim(10, 1));
    defer _ = s.pop(.pref_width);
    _ = try s.push(.pref_height, s.em(2, 0));
    defer _ = s.pop(.pref_height);
    {
        _ = try s.setNext(.pref_width, .childrenSum(1));
        _ = try s.setNext(.pref_height, .childrenSum(1));
        _ = try s.columnBegin();
        defer _ = s.columnEnd();
        _ = try s.pushTag("weak");
        defer _ = s.popTag();
        for (names) |n| _ = try widgets.label(s, n);
    }
    _ = try s.setNext(.pref_width, .childrenSum(1));
    _ = try s.setNext(.pref_height, .childrenSum(1));
    _ = try s.columnBegin();
    defer _ = s.columnEnd();
    _ = try widgets.label(s, hex);
    for (values) |v| _ = try widgets.label(s, try a.print("{d:.2}", .{v}));
}
