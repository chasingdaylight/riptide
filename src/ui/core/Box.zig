//! A box: the one element the interface is built of. Its links and what the
//! stacks gave it are rebuilt each frame; a box with a key keeps the rest
//! (its animation, view offset and focus) from frame to frame.
//!
//! After `UI_TextAlign`, `UI_BoxCustomDrawFunctionType`, `UI_BoxFlags`,
//! `UI_Box`, `UI_BoxRec`, `ui_box_is_nil` and `ui_box_rec_df`
//! (`src/ui/ui_core.h`, `ui_core.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. The
//! reference's nil box is `null`.

const std = @import("std");
const base = @import("base.zig");
const draw = @import("rstd").rgl.drawlist;
const fnt = @import("rstd").rgl.font.cache;
const key_mod = @import("key.zig");
const size = @import("size.zig");
const wm = @import("wm.zig");

const Allocator = std.mem.Allocator;
const Axis2 = base.Axis2;
const Bounds = base.Bounds;
const Key = key_mod.Key;
const PointF32 = base.PointF32;
const RGBAf32 = base.RGBAf32;

const Box = @This();

// links, rebuilt each frame
first: ?*Box = null,
last: ?*Box = null,
next: ?*Box = null,
prev: ?*Box = null,
parent: ?*Box = null,
child_count: u64 = 0,

// what the build gave it this frame
key: Key = .zero,
flags: Flags = 0,
tags_key: Key = .zero,
/// The string it was built from, with its `##` part.
string: []const u8 = "",
text_align: TextAlign = .left,
fixed_position: PointF32 = .zero,
fixed_size: PointF32 = .zero,
min_size: PointF32 = .zero,
/// Null on an axis where its size is fixed.
pref_size: [2]?size.Size = .{ null, null },
child_layout_axis: Axis2 = .x,
hover_cursor: wm.Cursor = .pointer,
/// The character that clicks it when typed in a focused parent.
fastpath_codepoint: ?u21 = null,
group_key: Key = .zero,
draw_bucket: ?*draw.Bucket = null,
custom_draw: ?CustomDraw = null,
/// Draws between the box's background and its text; not in the reference.
custom_underdraw: ?CustomDraw = null,
background_color: RGBAf32 = .blank,
text_color: RGBAf32 = .blank,
border_color: RGBAf32 = .blank,
font: ?fnt.Tag = null,
font_size: f32 = 0,
tab_size: f32 = 0,
text_raster_flags: fnt.RasterFlags = .{},
/// Indexed by rgl's `Corner`, as the reference's `Corner_00` to `_11`.
corner_radii: [4]f32 = @splat(0),
visual_margin: PointF32 = .zero,
blur_size: f32 = 0,
transparency: f32 = 0,
squish: f32 = 0,
text_padding: f32 = 0,

// what the build made of it this frame
display_fstrs: draw.FStrList = .empty,
display_fruns: draw.FRunList = .{},
rect: Bounds = .{},
fixed_position_animated: PointF32 = .zero,
position_delta: PointF32 = .zero,
fuzzy_match_ranges: base.FuzzyMatchRanges = &.{},

// kept from frame to frame
first_touched_build_index: u64 = 0,
last_touched_build_index: u64 = 0,
first_disabled_build_index: u64 = 0,
hot_t: f32 = 0,
active_t: f32 = 0,
disabled_t: f32 = 0,
focus_hot_t: f32 = 0,
focus_active_t: f32 = 0,
focus_active_disabled_t: f32 = 0,
view_off: PointF32 = .zero,
view_off_target: PointF32 = .zero,
view_bounds: PointF32 = .zero,
default_nav_focus_hot_key: Key = .zero,
default_nav_focus_active_key: Key = .zero,
default_nav_focus_next_hot_key: Key = .zero,
default_nav_focus_next_active_key: Key = .zero,

/// `UI_TextAlign`
pub const TextAlign = enum { left, center, right };

/// What the drawing code calls to draw a box its own way
/// (`UI_BoxCustomDrawFunctionType`); it draws into `bucket` with
/// `arena`, the frame's.
pub const CustomDrawFn = *const fn (box: *Box, bucket: *draw.Bucket, arena: Allocator, user_data: ?*anyopaque) fnt.Error!void;

pub const CustomDraw = struct {
    func: CustomDrawFn,
    user_data: ?*anyopaque = null,
};

/// `UI_BoxFlags`
pub const Flags = u64;
pub const flag = struct {
    // interaction
    pub const mouse_clickable: Flags = 1 << 0;
    pub const keyboard_clickable: Flags = 1 << 1;
    pub const drop_site: Flags = 1 << 2;
    pub const click_to_focus: Flags = 1 << 3;
    pub const scroll: Flags = 1 << 4;
    pub const view_scroll_x: Flags = 1 << 5;
    pub const view_scroll_y: Flags = 1 << 6;
    pub const view_clamp_x: Flags = 1 << 7;
    pub const view_clamp_y: Flags = 1 << 8;
    pub const focus_hot: Flags = 1 << 9;
    pub const focus_active: Flags = 1 << 10;
    pub const focus_hot_disabled: Flags = 1 << 11;
    pub const focus_active_disabled: Flags = 1 << 12;
    pub const default_focus_nav_x: Flags = 1 << 13;
    pub const default_focus_nav_y: Flags = 1 << 14;
    pub const default_focus_edit: Flags = 1 << 15;
    pub const focus_nav_skip: Flags = 1 << 16;
    pub const disable_truncated_hover: Flags = 1 << 17;
    pub const disabled: Flags = 1 << 18;

    // layout
    pub const floating_x: Flags = 1 << 19;
    pub const floating_y: Flags = 1 << 20;
    pub const fixed_width: Flags = 1 << 21;
    pub const fixed_height: Flags = 1 << 22;
    pub const allow_overflow_x: Flags = 1 << 23;
    pub const allow_overflow_y: Flags = 1 << 24;
    pub const skip_view_off_x: Flags = 1 << 25;
    pub const skip_view_off_y: Flags = 1 << 26;

    // appearance and animation
    pub const draw_drop_shadow: Flags = 1 << 27;
    pub const draw_background_blur: Flags = 1 << 28;
    pub const draw_background: Flags = 1 << 29;
    pub const draw_border: Flags = 1 << 30;
    pub const draw_side_top: Flags = 1 << 31;
    pub const draw_side_bottom: Flags = 1 << 32;
    pub const draw_side_left: Flags = 1 << 33;
    pub const draw_side_right: Flags = 1 << 34;
    pub const draw_text: Flags = 1 << 35;
    pub const draw_text_fastpath_codepoint: Flags = 1 << 36;
    pub const draw_text_weak: Flags = 1 << 37;
    pub const draw_hot_effects: Flags = 1 << 38;
    pub const draw_active_effects: Flags = 1 << 39;
    pub const draw_overlay: Flags = 1 << 40;
    pub const draw_bucket: Flags = 1 << 41;
    pub const draw_fade_top: Flags = 1 << 42;
    pub const draw_fade_bottom: Flags = 1 << 43;
    pub const draw_fade_left: Flags = 1 << 44;
    pub const draw_fade_right: Flags = 1 << 45;
    pub const clip: Flags = 1 << 46;
    pub const animate_pos_x: Flags = 1 << 47;
    pub const animate_pos_y: Flags = 1 << 48;
    pub const disable_text_trunc: Flags = 1 << 49;
    pub const disable_id_string: Flags = 1 << 50;
    pub const disable_focus_border: Flags = 1 << 51;
    pub const disable_focus_overlay: Flags = 1 << 52;
    pub const has_display_string: Flags = 1 << 53;
    pub const has_fuzzy_match_ranges: Flags = 1 << 54;
    pub const round_children_by_parent: Flags = 1 << 55;
    pub const squish_anchored: Flags = 1 << 56;

    // debug
    pub const debug: Flags = 1 << 63;

    // bundles
    pub const clickable: Flags = mouse_clickable | keyboard_clickable;
    pub const default_focus_nav: Flags = default_focus_nav_x | default_focus_nav_y | default_focus_edit;
    pub const floating: Flags = floating_x | floating_y;
    pub const fixed_size: Flags = fixed_width | fixed_height;
    pub const allow_overflow: Flags = allow_overflow_x | allow_overflow_y;
    pub const animate_pos: Flags = animate_pos_x | animate_pos_y;
    pub const view_scroll: Flags = view_scroll_x | view_scroll_y;
    pub const view_clamp: Flags = view_clamp_x | view_clamp_y;
    pub const disable_focus_effects: Flags = disable_focus_border | disable_focus_overlay;

    /// A per-axis flag on `axis`, from its x flag (`Flag_X << axis`).
    pub fn onAxis(x_flag: Flags, axis: Axis2) Flags {
        return x_flag << axis.index();
    }
};

pub fn has(self: *const Box, f: Flags) bool {
    return self.flags & f != 0;
}

/// The next box of a depth-first walk, and how many levels down (0 or 1)
/// and up it moved (`UI_BoxRec`).
pub const Rec = struct {
    next: ?*Box = null,
    push_count: i32 = 0,
    pop_count: i32 = 0,
};

/// Children before siblings, first to last (`ui_box_rec_df_pre`); the walk
/// does not leave `root`.
pub fn recDfPre(box: *Box, root: *const Box) Rec {
    return recDf(box, root, .pre);
}

/// Children before siblings, last to first (`ui_box_rec_df_post`).
pub fn recDfPost(box: *Box, root: *const Box) Rec {
    return recDf(box, root, .post);
}

const Order = enum { pre, post };

/// `ui_box_rec_df`
fn recDf(box: *Box, root: *const Box, comptime order: Order) Rec {
    const child = if (order == .pre) box.first else box.last;
    if (child) |c| return .{ .next = c, .push_count = 1 };
    var result: Rec = .{};
    var p: ?*Box = box;
    while (p) |b| : (p = b.parent) {
        if (b == root) break;
        const sib = if (order == .pre) b.next else b.prev;
        if (sib) |s| {
            result.next = s;
            break;
        }
        result.pop_count += 1;
    }
    return result;
}

/// The text shown: the string up to `##`, unless the box shows its whole
/// string (`ui_box_display_string`).
pub fn displayString(self: *const Box) []const u8 {
    if (self.has(flag.disable_id_string)) return self.string;
    return key_mod.displayPart(self.string);
}

/// The rectangle within every clipping ancestor's.
pub fn clippedRect(self: *const Box) Bounds {
    var rect = self.rect;
    var p = self.parent;
    while (p) |b| : (p = b.parent) {
        if (b.has(flag.clip)) rect = rect.intersect(b.rect);
    }
    return rect;
}

/// The position of the text's baseline start (`ui_box_text_position`);
/// metrics are zero without a font cache or a font.
pub fn textPosition(self: *const Box, cache: ?*fnt.Cache) PointF32 {
    const m: fnt.Metrics = if (cache) |c| (if (self.font) |f| c.metrics(f, self.font_size) else .{}) else .{};
    const r = self.rect;
    var p: PointF32 = .{
        .x = 0,
        .y = @floor((r.min.y + r.max.y) / 2 + m.ascent / 2 - m.descent / 2),
    };
    const text_dim = self.display_fruns.dim;
    switch (self.text_align) {
        .left => p.x = r.min.x + self.text_padding,
        .center => p.x = @max(@round((r.min.x + r.max.x) / 2 - text_dim.x / 2), r.min.x),
        .right => p.x = @max(@round(r.max.x - text_dim.x - self.text_padding), r.min.x),
    }
    p.x = @floor(p.x);
    return p;
}

/// The byte offset in the display string nearest `xy`
/// (`ui_box_char_pos_from_xy`); 0 without a font cache or a font.
pub fn charPosFromXy(self: *const Box, cache: ?*fnt.Cache, xy: PointF32) fnt.Error!usize {
    const c = cache orelse return 0;
    const f = self.font orelse return 0;
    return c.charPosFromX(f, self.font_size, 0, self.tab_size, self.displayString(), xy.x - self.textPosition(cache).x);
}
