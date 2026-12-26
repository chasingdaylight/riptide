//! A build: `beginBuild` takes the frame's input (the events and what the
//! reference asks the window manager), makes the roots and moves the
//! focus; the caller builds boxes; `endBuild` drops the boxes not built,
//! lays the tree out, places the menus and tooltips, animates, and leaves
//! the frame's output (the cursor, text for the clipboard).
//!
//! After `ui_begin_build` and `ui_end_build` (`src/ui/ui_core.c`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const anim = @import("anim.zig");
const base = @import("base.zig");
const event = @import("event.zig");
const fnt = @import("rstd").rgl.font.cache;
const hover = @import("hover.zig");
const menu_items = @import("menu_items.zig");
const nav = @import("nav.zig");
const submenu = @import("submenu.zig");
const theme = @import("theme.zig");
const wm = @import("wm.zig");
const Box = @import("Box.zig");
const State = @import("State.zig");

const Allocator = std.mem.Allocator;
const Bounds = base.Bounds;
const PointF32 = base.PointF32;
const flag = Box.flag;

/// What a frame gives the build: the reference's `ui_begin_build`
/// arguments, and the window manager's answers to what the build asks.
pub const FrameInput = struct {
    window: wm.Window,
    /// Eaten from by the build; must outlive it.
    events: *event.EventList,
    icon_info: theme.IconInfo = .{},
    theme: theme.Theme = .{},
    animation_info: theme.AnimationInfo = .{},
    /// Seconds since the last frame.
    real_dt: f32 = 0,
    /// The seconds animations move by this frame.
    animation_dt: f32 = 0,
    /// `wm_client_rect_from_window`
    client_rect: Bounds,
    /// `wm_mouse_from_window`, in client pixels.
    mouse: PointF32 = .zero,
    /// `wm_window_is_focused`
    window_focused: bool = true,
    /// `wm_get_modifiers`
    modifiers: wm.Modifiers = 0,
    /// `wm_key_is_down` of the left, middle and right buttons.
    mouse_buttons_down: [event.MouseButton.count]bool = @splat(false),
    /// `wm_get_system_info()->double_click_time`, in seconds.
    double_click_time: f32 = 0.5,
    /// `now_time_us`: the time of the frame, in microseconds, on the clock
    /// of the events' timestamps.
    now_us: u64 = 0,
    /// The clipboard's text, needed when an event pastes
    /// (`wm_get_clipboard_text`); a paste event without a string takes it.
    clipboard_text: ?[]const u8 = null,
};

/// What the build asks of the window manager, for the caller to do after
/// `endBuild`. Strings are in the build arena, valid until the next
/// `endBuild`.
pub const FrameOutput = struct {
    /// `wm_set_cursor`; null leaves the cursor as it is.
    cursor: ?wm.Cursor = null,
    /// `wm_set_clipboard_text`; null leaves the clipboard as it is.
    clipboard_text: ?[]const u8 = null,
};

pub const Error = fnt.Error;

/// Starts a frame's build (`ui_begin_build`): the boxes built until
/// `endBuild` go under the window's root.
pub fn beginBuild(self: *State, input: FrameInput) Error!void {
    const scratch = self.buildArena();
    self.input = input;
    self.output = .{};

    // per-build state
    self.stacks.reset();
    self.root = null;
    self.ctx_menu_touched_this_frame = false;
    self.is_animating = false;
    self.clipboard_copy_key = .zero;
    self.last_build_box_count = self.build_box_count;
    self.build_box_count = 0;
    self.tooltip_open = false;
    self.ctx_menu_changed = false;
    // from the last frame's dt, as the reference
    self.default_animation_rate = 1 - std.math.pow(f32, 2, -60 * self.animation_dt);
    self.tooltip_can_overflow_window = false;
    self.tooltip_anchor_key = .zero;
    self.tags_key_stack.clearRetainingCapacity();
    self.tags_cache.clearRetainingCapacity();
    self.autocomplete_string = "";

    try self.anim_cache.prune(self.gpa, scratch, self.build_index);
    try self.theme_cache.prune(self.gpa, scratch, self.build_index);

    for (input.events.nodes.items) |*n| {
        if (n.v.kind == .mouse_move) self.last_time_mousemoved_us = input.now_us;
        if (n.v.flags & event.event_flag.paste != 0 and n.v.string.len == 0) {
            if (input.clipboard_text) |text| n.v.string = try scratch.dupe(u8, text);
        }
    }

    // a button held down outside the interface makes the external key active
    for (&self.active_box_key, input.mouse_buttons_down) |*k, down| {
        if (k.isZero() and down) {
            k.* = self.external_key;
        } else if (k.eql(self.external_key) and !down) {
            k.* = .zero;
        }
    }

    self.theme = input.theme;
    self.events = input.events;
    self.window = input.window;
    const mouse_recent = self.last_time_mousemoved_us + 500000 >= input.now_us;
    self.mouse = if (input.window_focused or mouse_recent) input.mouse else .{ .x = -100, .y = -100 };
    self.animation_dt = input.animation_dt;
    self.icon_info = .{ .icon_font = input.icon_info.icon_font };
    for (std.enums.values(theme.IconKind)) |k| {
        self.icon_info.icon_kind_text_map.set(k, try scratch.dupe(u8, input.icon_info.icon_kind_text_map.get(k)));
    }
    self.animation_info = input.animation_info;

    try nav.defaultNavigation(self, scratch);

    // the focus keys set last frame take effect
    var boxes = self.boxes.valueIterator();
    while (boxes.next()) |bp| {
        const b = bp.*;
        b.default_nav_focus_hot_key = b.default_nav_focus_next_hot_key;
        b.default_nav_focus_active_key = b.default_nav_focus_next_active_key;
    }

    const window_id = @backingInt(input.window);
    const window_size = input.client_rect.size();
    _ = try self.setNext(.fixed_width, window_size.x);
    _ = try self.setNext(.fixed_height, window_size.y);
    _ = try self.setNext(.child_layout_axis, .x);
    const root = try self.buildBoxFromPrint(0, "###{x}", .{window_id});
    _ = try self.push(.parent, root);
    self.root = root;

    // the tooltip's root, at the mouse
    {
        _ = try self.push(.fixed_x, self.mouse.x + 15);
        defer _ = self.pop(.fixed_x);
        _ = try self.push(.fixed_y, self.mouse.y + 15);
        defer _ = self.pop(.fixed_y);
        _ = try self.push(.pref_width, .childrenSum(1));
        defer _ = self.pop(.pref_width);
        _ = try self.push(.pref_height, .childrenSum(1));
        defer _ = self.pop(.pref_height);
        _ = try self.setNext(.child_layout_axis, .y);
        self.tooltip_root = try self.buildBoxFromPrint(0, "###tooltip_{x}", .{window_id});
    }

    self.ctx_menu_open = self.next_ctx_menu_open;
    self.ctx_menu_anchor_key = self.next_ctx_menu_anchor_key;
    submenu.takeKeys(self);
    const in_submenu = self.submenu.focused;

    // the submenu of the context menu, placed once that is laid out; first,
    // so that it is drawn over it
    {
        const at = if (self.submenu.root) |r| r.rect.min else PointF32.zero;
        _ = try self.setNext(.fixed_x, at.x);
        _ = try self.setNext(.fixed_y, at.y);
        _ = try self.setNext(.pref_width, .childrenSum(1));
        _ = try self.setNext(.pref_height, .childrenSum(1));
        _ = try self.setNext(.focus_hot, if (in_submenu) .on else .none);
        _ = try self.setNext(.focus_active, if (in_submenu) .on else .none);
        _ = try self.setNext(.child_layout_axis, .y);
        const nav_y: Box.Flags = if (in_submenu) flag.default_focus_nav_y else 0;
        const looks: Box.Flags = if (self.submenu.key.isZero()) 0 else flag.clickable | flag.draw_drop_shadow;
        self.submenu.root = try self.buildBoxFromPrint(looks | nav_y, "###submenu_{x}", .{window_id});
    }

    // the context menu's root, at its anchor
    {
        if (self.boxFromKey(self.ctx_menu_anchor_key)) |a| self.ctx_menu_anchor_box_last_pos = a.rect.min;
        const anchor = self.ctx_menu_anchor_box_last_pos.add(self.ctx_menu_anchor_off);
        _ = try self.push(.fixed_x, anchor.x);
        defer _ = self.pop(.fixed_x);
        _ = try self.push(.fixed_y, anchor.y);
        defer _ = self.pop(.fixed_y);
        _ = try self.push(.pref_width, .childrenSum(1));
        defer _ = self.pop(.pref_width);
        _ = try self.push(.pref_height, .childrenSum(1));
        defer _ = self.pop(.pref_height);
        _ = try self.push(.focus_hot, if (in_submenu) .none else .on);
        defer _ = self.pop(.focus_hot);
        _ = try self.push(.focus_active, if (in_submenu) .none else .on);
        defer _ = self.pop(.focus_active);
        _ = try self.push(.squish, 0.1 - self.ctx_menu_open_t * 0.1);
        defer _ = self.pop(.squish);
        _ = try self.push(.transparency, 1 - self.ctx_menu_open_t);
        defer _ = self.pop(.transparency);
        _ = try self.setNext(.child_layout_axis, .y);
        const nav_y: Box.Flags = if (self.ctx_menu_open) flag.default_focus_nav_y else 0;
        self.ctx_menu_root = try self.buildBoxFromPrint(flag.clickable | flag.squish_anchored | flag.draw_drop_shadow | nav_y, "###ctx_menu_{x}", .{window_id});
    }

    // without an active box, nothing is hot until a box says so
    var has_active = false;
    for (self.active_box_key) |k| has_active = has_active or !k.isZero();
    if (!has_active) self.hot_box_key = .zero;
    self.drop_hot_box_key = .zero;

    // an active box that is disabled, or gone, is active no more
    for (&self.active_box_key) |*k| {
        if (k.isZero()) continue;
        const box = self.boxFromKey(k.*) orelse {
            k.* = .zero;
            continue;
        };
        if (box.has(flag.disabled)) k.* = .zero;
    }

    if (self.anyCtxMenuIsOpen() and self.slotPress(.cancel)) self.ctxMenuClose();
}

/// Ends the build (`ui_end_build`). Panics without `beginBuild`.
pub fn endBuild(self: *State) Allocator.Error!void {
    const root = self.root orelse @panic("endBuild without beginBuild");
    try pruneBoxes(self);

    try self.layoutRoot(root, .x);
    try self.layoutRoot(root, .y);

    if (!self.ctx_menu_touched_this_frame) self.ctxMenuClose();
    try placeFloatingRoots(self);
    roundChildren(self);
    anim.animateFrame(self);

    // a box without a key takes its group's hot animation
    var it: ?*Box = root;
    while (it) |b| : (it = b.recDfPre(root).next) {
        if (b.key.isZero() and !b.group_key.isZero()) {
            b.hot_t = if (self.boxFromKey(b.group_key)) |g| g.hot_t else 0;
        }
    }

    // what the menus' boxes did not take, the menus do
    if (self.ctx_menu_open and !self.submenu.key.isZero()) if (self.submenu.root) |m| {
        _ = self.signalFromBox(m);
    };
    if (self.ctx_menu_open) if (self.ctx_menu_root) |m| {
        _ = self.signalFromBox(m);
    };

    // a click no box took closes the menu
    var ev: ?*event.EventNode = null;
    while (self.nextEvent(ev)) |n| {
        ev = n;
        if (n.v.kind == .press and (n.v.key == .left_mouse_button or n.v.key == .right_mouse_button)) self.ctxMenuClose();
    }

    hoverCursor(self);
    try hover.clipboardCommit(self);
    try hover.stringHover(self, root);

    self.build_index += 1;
    _ = self.build_arenas[self.build_index % 2].reset(.retain_capacity);
}

/// Drops the boxes not built this frame (and any without a key).
fn pruneBoxes(self: *State) Allocator.Error!void {
    var stale: std.ArrayList(u64) = .empty;
    defer stale.deinit(self.gpa);
    var it = self.boxes.iterator();
    while (it.next()) |e| {
        const b = e.value_ptr.*;
        if (b.last_touched_build_index < self.build_index or b.key.isZero()) try stale.append(self.gpa, e.key_ptr.*);
    }
    try self.free_boxes.ensureUnusedCapacity(self.gpa, stale.items.len);
    for (stale.items) |k| {
        const kv = self.boxes.fetchRemove(k) orelse continue;
        self.free_boxes.appendAssumeCapacity(kv.value);
    }
}

/// The menu at its anchor, the tooltip under its anchor or over it, both within the
/// window (the tooltip unless it may overflow), laid out again.
fn placeFloatingRoots(self: *State) Allocator.Error!void {
    const menu = self.ctx_menu_root;
    const tip = self.tooltip_root;

    if (menu) |m| if (self.ctx_menu_touched_this_frame and !self.ctx_menu_changed) {
        if (self.boxFromKey(self.ctx_menu_anchor_key)) |anchor| {
            const pos = anchor.rect.min.add(self.ctx_menu_anchor_off);
            m.rect = m.rect.shift(pos.sub(m.rect.min));
            m.fixed_position = m.rect.min;
            m.fixed_size = m.rect.size();
        }
    };

    if (tip) |t| if (!self.tooltip_anchor_key.isZero()) {
        if (self.boxFromKey(self.tooltip_anchor_key)) |anchor| {
            const d = t.rect.size();
            const gap = anchor.font_size * 0.5;
            t.rect.min = .{ .x = anchor.rect.min.x, .y = anchor.rect.max.y + gap };
            // above an anchor at the window's bottom, which it would cover (not the reference's)
            if (t.rect.min.y + d.y > self.input.client_rect.max.y and anchor.rect.min.y - gap >= d.y) t.rect.min.y = anchor.rect.min.y - gap - d.y;
            t.fixed_position = t.rect.min;
            t.rect.max = t.rect.min.add(d);
        } else {
            t.rect = .{ .min = .{ .x = 10000, .y = 10000 }, .max = .{ .x = 10000, .y = 10000 } };
        }
    };

    const window = self.input.client_rect;
    const floating = [_]struct { box: ?*Box, contain: bool }{
        .{ .box = tip, .contain = !self.tooltip_can_overflow_window },
        .{ .box = menu, .contain = true },
        // after its menu, which it goes beside
        .{ .box = self.submenu.root, .contain = true },
    };
    for (floating) |fr| {
        const r = fr.box orelse continue;
        const c: f32 = if (fr.contain) 1 else 0;
        var rect = r.rect;
        if (r == self.submenu.root) if (submenu.position(self, rect.size())) |at| {
            rect = rect.shift(at.sub(rect.min));
        };
        rect = rect.shift(.{ .x = -@max(0, rect.max.x - window.max.x) * c, .y = -@max(0, rect.max.y - window.max.y) * c });
        rect = rect.shift(.{ .x = @max(0, window.min.x - rect.min.x) * c, .y = @max(0, window.min.y - rect.min.y) * c });
        r.fixed_position = rect.min;
        r.fixed_size = rect.size();
        r.rect = rect;
        try self.layoutRoot(r, .x);
        try self.layoutRoot(r, .y);
        if (r == menu) menu_items.laidOut(self, &self.ctx_menu_items, r);
        if (r == self.submenu.root) menu_items.laidOut(self, &self.submenu.items, r);
    }
}

/// A box that rounds its children gives its corners' radii to the boxes
/// in its corners.
fn roundChildren(self: *State) void {
    var boxes = self.boxes.valueIterator();
    while (boxes.next()) |bp| {
        const box = bp.*;
        if (!box.has(flag.round_children_by_parent)) continue;
        const r = box.rect;
        var it: ?*Box = box;
        while (it) |b| : (it = b.recDfPre(box).next) {
            const left = @floor(b.rect.min.x) <= @floor(r.min.x);
            const right = @floor(b.rect.max.x) >= @floor(r.max.x);
            const top = @floor(b.rect.min.y) <= @floor(r.min.y);
            const bottom = @floor(b.rect.max.y) >= @floor(r.max.y);
            if (left and top) b.corner_radii[0] = box.corner_radii[0];
            if (right and top) b.corner_radii[2] = box.corner_radii[2];
            if (left and bottom) b.corner_radii[1] = box.corner_radii[1];
            if (right and bottom) b.corner_radii[3] = box.corner_radii[3];
        }
        if (box.first) |f| {
            f.corner_radii[0] = box.corner_radii[0];
            f.corner_radii[2] = box.corner_radii[2];
        }
        if (box.last) |l| {
            l.corner_radii[1] = box.corner_radii[1];
            l.corner_radii[3] = box.corner_radii[3];
        }
    }
}

/// The cursor of the active box, or else the hot one.
fn hoverCursor(self: *State) void {
    if (self.active_box_key[0].eql(self.external_key)) return;
    const active = self.boxFromKey(self.active_box_key[0]);
    const box = active orelse self.boxFromKey(self.hot_box_key);
    var cursor: wm.Cursor = .pointer;
    if (box) |b| {
        cursor = b.hover_cursor;
        if (b.has(flag.disabled) and b.has(flag.clickable)) cursor = .disabled;
    }
    if (self.input.window_focused or active != null) self.output.cursor = cursor;
}
