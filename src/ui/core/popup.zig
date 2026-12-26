//! Tooltips and context menus, built under roots of their own that float
//! over the window, and the rows and columns the tooltip is made of.
//!
//! After `ui_tooltip_begin_base`, `ui_tooltip_end_base`, `ui_tooltip_begin`,
//! `ui_tooltip_end`, `ui_ctx_menu_open`, `ui_ctx_menu_close`,
//! `ui_begin_ctx_menu`, `ui_end_ctx_menu`, `ui_ctx_menu_is_open` and
//! `ui_any_ctx_menu_is_open` (`src/ui/ui_core.c`), and `ui_row_begin` to
//! `ui_named_column_end` (`src/ui/ui_basic_widgets.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const base = @import("base.zig");
const fnt = @import("rstd").rgl.font.cache;
const key_mod = @import("key.zig");
const menu_items = @import("menu_items.zig");
const signal = @import("signal.zig");
const size = @import("size.zig");
const stacks = @import("stacks.zig");
const Box = @import("Box.zig");
const State = @import("State.zig");
const submenu = @import("submenu.zig");

const Key = key_mod.Key;
const Size = size.Size;
const flag = Box.flag;

/// Panics outside a build: the roots are made by `beginBuild`.
fn roots(self: *const State) struct { root: *Box, tooltip: *Box, ctx_menu: *Box } {
    return .{
        .root = self.root orelse @panic("tooltip or menu outside a build"),
        .tooltip = self.tooltip_root orelse @panic("tooltip outside a build"),
        .ctx_menu = self.ctx_menu_root orelse @panic("menu outside a build"),
    };
}

/// Builds under the tooltip's root until `tooltipEndBase`, at the bottom
/// font size, with tags starting over (`ui_tooltip_begin_base`).
pub fn tooltipBeginBase(self: *State) fnt.Error!void {
    const r = roots(self);
    self.tooltip_open = true;
    _ = try self.push(.parent, r.root);
    _ = try self.push(.parent, r.tooltip);
    _ = try self.push(.flags, 0);
    _ = try self.push(.text_raster_flags, self.bottom(.text_raster_flags));
    _ = try self.push(.font_size, self.bottom(.font_size));
    _ = try self.pushTag(".");
    _ = try self.pushTag("floating");
}

/// `ui_tooltip_end_base`
pub fn tooltipEndBase(self: *State) void {
    _ = self.popTag();
    _ = self.popTag();
    _ = self.pop(.font_size);
    _ = self.pop(.text_raster_flags);
    _ = self.pop(.flags);
    _ = self.pop(.parent);
    _ = self.pop(.parent);
}

/// A bordered, padded tooltip whose contents are centered text-sized rows
/// (`ui_tooltip_begin`).
pub fn tooltipBegin(self: *State) fnt.Error!void {
    try tooltipBeginBase(self);
    _ = try self.setNext(.squish, 0.1 - self.tooltip_open_t * 0.1);
    _ = try self.setNext(.transparency, 1 - self.tooltip_open_t);
    {
        _ = try self.push(.flags, flag.draw_border | flag.draw_background | flag.draw_background_blur | flag.draw_drop_shadow | flag.squish_anchored);
        defer _ = self.pop(.flags);
        _ = try self.push(.pref_width, .childrenSum(1));
        defer _ = self.pop(.pref_width);
        _ = try self.push(.pref_height, .childrenSum(1));
        defer _ = self.pop(.pref_height);
        try self.pushCornerRadius(self.top(.font_size) * 0.25);
        defer self.popCornerRadius();
        _ = try columnBegin(self);
    }
    try spacerAcross(self, .pref_width);
    try sized(self, rowBegin);
    try spacerAcross(self, .pref_height);
    try sized(self, columnBegin);
    _ = try self.push(.pref_width, .textDim(10, 1));
    _ = try self.push(.pref_height, self.em(2, 1));
    _ = try self.push(.text_alignment, .center);
}

/// `ui_tooltip_end`
pub fn tooltipEnd(self: *State) fnt.Error!void {
    _ = self.pop(.text_alignment);
    _ = self.pop(.pref_width);
    _ = self.pop(.pref_height);
    _ = columnEnd(self);
    try spacerAcross(self, .pref_height);
    _ = rowEnd(self);
    try spacerAcross(self, .pref_width);
    _ = columnEnd(self);
    tooltipEndBase(self);
}

/// A spacer of an em, of no size on the other axis.
fn spacerAcross(self: *State, comptime other: stacks.Id) fnt.Error!void {
    _ = try self.push(other, .px(0, 1));
    defer _ = self.pop(other);
    _ = try self.spacer(self.em(1, 1));
}

/// A row or column begun sized by its children.
fn sized(self: *State, begin: *const fn (*State) fnt.Error!*Box) fnt.Error!void {
    _ = try self.push(.pref_width, .childrenSum(1));
    defer _ = self.pop(.pref_width);
    _ = try self.push(.pref_height, .childrenSum(1));
    defer _ = self.pop(.pref_height);
    _ = try begin(self);
}

/// Opens the menu `key` next frame, at `anchor_off` from the box
/// `anchor_box_key` (`ui_ctx_menu_open`).
pub fn ctxMenuOpen(self: *State, key: Key, anchor_box_key: Key, anchor_off: base.PointF32) void {
    self.next_ctx_menu_open = true;
    self.ctx_menu_changed = true;
    self.ctx_menu_open_t = 0;
    self.ctx_menu_key = key;
    self.next_ctx_menu_anchor_key = anchor_box_key;
    self.ctx_menu_anchor_off = .{ .x = @trunc(anchor_off.x), .y = @trunc(anchor_off.y) };
    self.ctx_menu_touched_this_frame = true;
    self.ctx_menu_anchor_box_last_pos = .zero;
    self.ctx_menu_items = .{};
    submenu.submenuClose(self);
    if (self.ctx_menu_root) |r| {
        r.default_nav_focus_active_key = .zero;
        r.default_nav_focus_next_active_key = .zero;
    }
}

/// `ui_ctx_menu_close`
pub fn ctxMenuClose(self: *State) void {
    self.next_ctx_menu_open = false;
}

/// Builds under the menu's root until `endCtxMenu`; true when menu `key`
/// is open and its contents should be built (`ui_begin_ctx_menu`). Call
/// `endCtxMenu` either way.
pub fn beginCtxMenu(self: *State, key: Key) fnt.Error!bool {
    const r = roots(self);
    try pushMenu(self, r.ctx_menu);
    const is_open = key.eql(self.ctx_menu_key) and self.ctx_menu_open;
    if (is_open) {
        self.ctx_menu_touched_this_frame = true;
        try dress(self, r.ctx_menu);
        try menu_items.begin(self, &self.ctx_menu_items, r.ctx_menu);
    }
    self.is_in_open_ctx_menu = is_open;
    return is_open;
}

/// Builds under the menu `menu`, with the stacks as at the start.
pub fn pushMenu(self: *State, menu: *Box) fnt.Error!void {
    _ = try self.push(.parent, roots(self).root);
    _ = try self.push(.parent, menu);
    _ = try self.push(.pref_width, self.bottom(.pref_width));
    _ = try self.push(.pref_height, self.bottom(.pref_height));
    _ = try self.push(.focus_hot, .root);
    _ = try self.push(.focus_active, .root);
    _ = try self.pushTag(".");
}

/// Ends `pushMenu`.
pub fn popMenu(self: *State) void {
    _ = self.popTag();
    _ = self.pop(.focus_active);
    _ = self.pop(.focus_hot);
    _ = self.pop(.pref_width);
    _ = self.pop(.pref_height);
    _ = self.pop(.parent);
    _ = self.pop(.parent);
}

/// Gives an open menu its looks.
pub fn dress(self: *State, m: *Box) fnt.Error!void {
    _ = try self.pushTag("floating");
    defer _ = self.popTag();
    m.flags |= flag.round_children_by_parent | flag.draw_background_blur | flag.draw_background |
        flag.disable_focus_overlay | flag.draw_border | flag.clip | flag.clickable;
    m.corner_radii = @splat(self.top(.font_size) * 0.25);
    m.tags_key = self.topTagsKey();
    m.blur_size = self.top(.blur_size);
    m.text_color = try self.colorFromName("text");
    m.background_color = try self.colorFromName("background");
}

/// `ui_end_ctx_menu`
pub fn endCtxMenu(self: *State) fnt.Error!void {
    if (self.is_in_open_ctx_menu) {
        self.is_in_open_ctx_menu = false;
        try menu_items.end(self, &self.ctx_menu_items, roots(self).ctx_menu);
    }
    popMenu(self);
}

/// `ui_ctx_menu_is_open`
pub fn ctxMenuIsOpen(self: *const State, key: Key) bool {
    return self.ctx_menu_open and key.eql(self.ctx_menu_key);
}

/// `ui_any_ctx_menu_is_open`
pub fn anyCtxMenuIsOpen(self: *const State) bool {
    return self.ctx_menu_open;
}

/// `ui_row_begin`: a box laying out its children across, pushed as parent.
pub fn rowBegin(self: *State) fnt.Error!*Box {
    return namedRowBegin(self, "");
}

/// `ui_row_end`
pub fn rowEnd(self: *State) signal.Signal {
    return namedRowEnd(self);
}

/// `ui_column_begin`: a box laying out its children down, pushed as parent.
pub fn columnBegin(self: *State) fnt.Error!*Box {
    return namedColumnBegin(self, "");
}

/// `ui_column_end`
pub fn columnEnd(self: *State) signal.Signal {
    return namedColumnEnd(self);
}

/// `ui_named_row_begin`
pub fn namedRowBegin(self: *State, string: []const u8) fnt.Error!*Box {
    _ = try self.setNext(.child_layout_axis, .x);
    const box = try self.buildBoxFromString(0, string);
    _ = try self.push(.parent, box);
    return box;
}

/// Pops the row and returns its signal (`ui_named_row_end`). Panics when
/// no parent is pushed: an end without its begin.
pub fn namedRowEnd(self: *State) signal.Signal {
    const box = self.pop(.parent) orelse @panic("row or column ended without its begin");
    return self.signalFromBox(box);
}

/// `ui_named_column_begin`
pub fn namedColumnBegin(self: *State, string: []const u8) fnt.Error!*Box {
    _ = try self.setNext(.child_layout_axis, .y);
    const box = try self.buildBoxFromString(0, string);
    _ = try self.push(.parent, box);
    return box;
}

/// `ui_named_column_end`; panics as `namedRowEnd` does.
pub fn namedColumnEnd(self: *State) signal.Signal {
    return namedRowEnd(self);
}
