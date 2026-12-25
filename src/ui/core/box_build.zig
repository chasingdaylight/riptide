//! Building boxes: a box from a key (found in the cache or made), from a
//! string hashed under the nearest keyed ancestor, and what a box can be
//! equipped with: its text, fancy strings, fuzzy match ranges, a draw
//! bucket and a custom draw function.
//!
//! After `ui_spacer`, `ui_build_box_from_key`, `ui_active_seed_key`,
//! `ui_build_box_from_string`, `ui_build_box_from_stringf`, the
//! `ui_box_equip_*` functions, `ui_box_text_position` and
//! `ui_box_char_pos_from_xy` (`src/ui/ui_core.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const base = @import("base.zig");
const draw = @import("rstd").rgl.drawlist;
const fnt = @import("rstd").rgl.font.cache;
const focus = @import("focus.zig");
const key_mod = @import("key.zig");
const signal = @import("signal.zig");
const size = @import("size.zig");
const stack_api = @import("stack_api.zig");
const Box = @import("Box.zig");
const State = @import("State.zig");

const Allocator = std.mem.Allocator;
const Key = key_mod.Key;
const flag = Box.flag;

/// A box with no size on the parent's layout axis but `s`, and no key
/// (`ui_spacer`).
pub fn spacer(self: *State, s: size.Size) Allocator.Error!signal.Signal {
    const axis: base.Axis2 = if (self.stacks.parent.top()) |p| p.child_layout_axis else .x;
    _ = try self.setNextPrefSize(axis, s);
    const box = try buildBoxFromKey(self, 0, .zero);
    return self.signalFromBox(box);
}

/// The box with `key`, from the cache or new, made a child of the top
/// parent and given the stacks' values; a key already built this frame
/// makes a box without identity, as does the zero key
/// (`ui_build_box_from_key`). Pops what `setNext` pushed.
pub fn buildBoxFromKey(self: *State, flags: Box.Flags, key_in: Key) Allocator.Error!*Box {
    self.build_box_count += 1;
    const s = &self.stacks;
    const parent = s.parent.top();

    var key = key_in;
    var cached = self.boxFromKey(key);
    const last_flags: Box.Flags = if (cached) |b| b.flags else 0;
    if (cached) |b| {
        // a duplicate key: a box without identity
        if (b.last_touched_build_index == self.build_index) {
            cached = null;
            key = .zero;
        }
    }
    const first_frame = cached == null;
    const transient = key.isZero();

    const box: *Box = cached orelse box: {
        self.is_animating = self.is_animating or !transient;
        if (transient) break :box try self.buildArena().create(Box);
        try self.boxes.ensureUnusedCapacity(self.gpa, 1);
        const b = self.free_boxes.pop() orelse try self.arena.allocator().create(Box);
        b.* = .{};
        self.boxes.putAssumeCapacityNoClobber(key.v, b);
        break :box b;
    };
    if (transient) box.* = .{};

    // what is rebuilt each frame
    box.first = null;
    box.last = null;
    box.next = null;
    box.prev = null;
    box.parent = null;
    box.child_count = 0;
    box.flags = 0;
    box.hover_cursor = .pointer;
    box.pref_size = .{ null, null };
    box.draw_bucket = null;
    // unlike the reference, which keeps them pointing into a reset arena
    box.string = "";
    box.display_fstrs = .empty;
    box.display_fruns = .{};
    box.fuzzy_match_ranges = &.{};

    if (parent) |p| {
        box.prev = p.last;
        if (p.last) |l| l.next = box else p.first = box;
        p.last = box;
        p.child_count += 1;
        box.parent = p;
    }

    box.key = key;
    box.flags = (flags | s.flags.top()) & ~s.omit_flags.top();
    box.fastpath_codepoint = s.fastpath_codepoint.top();
    box.group_key = s.group_key.top();

    if (focus.isFocusActive(self) and box.has(flag.default_focus_nav) and self.default_nav_root_key.isZero()) {
        self.default_nav_root_key = box.key;
    }

    if (first_frame) {
        box.first_touched_build_index = self.build_index;
        box.disabled_t = if (box.has(flag.disabled)) 1 else 0;
    }
    box.last_touched_build_index = self.build_index;
    if (box.has(flag.disabled) and (last_flags & flag.disabled == 0 or first_frame)) {
        box.first_disabled_build_index = self.build_index;
    }

    if (!s.fixed_x.isEmpty()) {
        box.flags |= flag.floating_x;
        box.fixed_position.x = s.fixed_x.top();
    }
    if (!s.fixed_y.isEmpty()) {
        box.flags |= flag.floating_y;
        box.fixed_position.y = s.fixed_y.top();
    }
    if (!s.fixed_width.isEmpty()) {
        box.flags |= flag.fixed_width;
        box.fixed_size.x = s.fixed_width.top();
    } else {
        box.pref_size[0] = s.pref_width.top();
    }
    if (!s.fixed_height.isEmpty()) {
        box.flags |= flag.fixed_height;
        box.fixed_size.y = s.fixed_height.top();
    } else {
        box.pref_size[1] = s.pref_height.top();
    }
    box.min_size = .{ .x = s.min_width.top(), .y = s.min_height.top() };

    if (focus.isKeyAutoFocusActive(self, key)) _ = try self.setNext(.focus_active, .on);
    if (focus.isKeyAutoFocusHot(self, key)) _ = try self.setNext(.focus_hot, .on);
    if (s.focus_hot.top() == .on) box.flags |= flag.focus_hot;
    if (s.focus_active.top() == .on) box.flags |= flag.focus_active;
    if (box.has(flag.focus_hot) and !focus.isFocusHot(self)) box.flags |= flag.focus_hot_disabled;
    if (box.has(flag.focus_active) and !focus.isFocusActive(self)) box.flags |= flag.focus_active_disabled;

    box.text_align = s.text_alignment.top();
    box.child_layout_axis = s.child_layout_axis.top();
    box.font = s.font.top();
    box.font_size = s.font_size.top();
    box.tab_size = s.tab_size.top();
    box.text_raster_flags = s.text_raster_flags.top();
    box.corner_radii = .{ s.corner_radius_00.top(), s.corner_radius_01.top(), s.corner_radius_10.top(), s.corner_radius_11.top() };
    box.visual_margin = .{ .x = s.visual_margin_x.top(), .y = s.visual_margin_y.top() };
    box.blur_size = s.blur_size.top();
    box.transparency = s.transparency.top();
    box.squish = s.squish.top();
    box.text_padding = s.text_padding.top();
    box.hover_cursor = s.hover_cursor.top();
    box.custom_draw = null;
    box.custom_underdraw = null;
    box.tags_key = self.topTagsKey();
    if (box.has(flag.draw_background)) {
        box.background_color = if (!s.background_color.isEmpty()) s.background_color.top() else try self.colorFromName("background");
    }
    if (box.has(flag.draw_text)) {
        box.text_color = if (!s.text_color.isEmpty()) s.text_color.top() else try self.colorFromName("text");
    }
    const sides = flag.draw_border | flag.draw_side_right | flag.draw_side_left | flag.draw_side_top | flag.draw_side_bottom;
    if (box.has(sides)) {
        box.border_color = if (!s.border_color.isEmpty()) s.border_color.top() else try self.colorFromName("border");
    }

    stack_api.autoPopAll(self);
    return box;
}

/// The key of the nearest keyed ancestor of the boxes now built
/// (`ui_active_seed_key`).
pub fn activeSeedKey(self: *const State) Key {
    var p = self.stacks.parent.top();
    while (p) |b| : (p = b.parent) {
        if (!b.key.isZero()) return b.key;
    }
    return .zero;
}

/// A box keyed by `string` under the nearest keyed ancestor, showing it if
/// it draws text (`ui_build_box_from_string`).
pub fn buildBoxFromString(self: *State, flags: Box.Flags, string: []const u8) fnt.Error!*Box {
    const key: Key = .fromString(activeSeedKey(self), string);
    const box = try buildBoxFromKey(self, flags, key);
    if (flags & flag.draw_text != 0) try equipDisplayString(self, box, string);
    return box;
}

/// `ui_build_box_from_stringf`
pub fn buildBoxFromPrint(self: *State, flags: Box.Flags, comptime fmt: []const u8, args: anytype) fnt.Error!*Box {
    return buildBoxFromString(self, flags, try self.buildArena().print(fmt, args));
}

/// Gives `box` its string, and lays out its display part in the box's
/// font, the fastpath character underlined (`ui_box_equip_display_string`).
pub fn equipDisplayString(self: *State, box: *Box, string: []const u8) fnt.Error!void {
    const arena = self.buildArena();
    box.string = try arena.dupe(u8, string);
    box.flags |= flag.has_display_string;
    if (!box.has(flag.draw_text)) return;
    const f = box.font orelse return;
    const display = box.displayString();
    const params: draw.FStrParams = .{ .font = f, .raster_flags = box.text_raster_flags, .color = box.text_color, .size = box.font_size };
    var list: draw.FStrList = .empty;
    const fastpath: ?u21 = if (box.has(flag.draw_text_fastpath_codepoint)) box.fastpath_codepoint else null;
    if (fastpath) |cp| {
        var buf: [4]u8 = undefined;
        const n = std.unicode.utf8Encode(cp, &buf) catch 0;
        if (n != 0) if (std.ascii.findIgnoreCase(display, buf[0..n])) |pos| {
            var underlined = params;
            underlined.underline_thickness = 3;
            try list.push(arena, .{ .string = display[0..pos], .params = params });
            try list.push(arena, .{ .string = display[pos..][0..n], .params = underlined });
            try list.push(arena, .{ .string = display[pos + n ..], .params = params });
        };
    }
    if (list.items.items.len == 0) try list.push(arena, .{ .string = display, .params = params });
    box.display_fstrs = try list.copy(arena);
    try layOut(self, box);
}

/// Gives `box` fancy strings to show (`ui_box_equip_display_fstrs`).
pub fn equipDisplayFstrs(self: *State, box: *Box, strings: *const draw.FStrList) fnt.Error!void {
    const arena = self.buildArena();
    box.flags |= flag.has_display_string;
    box.string = try strings.toString(arena, self.iconFont());
    box.display_fstrs = try strings.copy(arena);
    try layOut(self, box);
}

/// `ui_box_equip_fuzzy_match_ranges`
pub fn equipFuzzyMatchRanges(self: *State, box: *Box, matches: base.FuzzyMatchRanges) Allocator.Error!void {
    box.flags |= flag.has_fuzzy_match_ranges;
    box.fuzzy_match_ranges = try self.buildArena().dupe(base.RangeU64, matches);
}

/// Draws `bucket` with the box; a second bucket is added to the first
/// (`ui_box_equip_draw_bucket`).
pub fn equipDrawBucket(self: *State, box: *Box, bucket: *draw.Bucket) Allocator.Error!void {
    box.flags |= flag.draw_bucket;
    if (box.draw_bucket) |b| {
        try b.subBucket(self.buildArena(), bucket);
    } else {
        box.draw_bucket = bucket;
    }
}

/// `ui_box_equip_custom_draw`
pub fn equipCustomDraw(self: *State, box: *Box, func: Box.CustomDrawFn, user_data: ?*anyopaque) void {
    _ = self;
    box.custom_draw = .{ .func = func, .user_data = user_data };
}

/// Has `func` draw between the box's background and its text, as
/// `equipCustomDraw` does over both.
pub fn equipCustomUnderdraw(self: *State, box: *Box, func: Box.CustomDrawFn, user_data: ?*anyopaque) void {
    _ = self;
    box.custom_underdraw = .{ .func = func, .user_data = user_data };
}

/// `ui_box_text_position`, in the state's font cache.
pub fn textPosition(self: *const State, box: *const Box) base.PointF32 {
    return box.textPosition(self.font_cache);
}

/// `ui_box_char_pos_from_xy`, in the state's font cache.
pub fn charPosFromXy(self: *const State, box: *const Box, xy: base.PointF32) fnt.Error!usize {
    return box.charPosFromXy(self.font_cache, xy);
}

/// The display strings laid out, if there is a font cache.
fn layOut(self: *State, box: *Box) fnt.Error!void {
    const cache = self.font_cache orelse return;
    box.display_fruns = try draw.frunsFromFstrs(self.buildArena(), cache, self.iconFont(), box.tab_size, &box.display_fstrs);
}
