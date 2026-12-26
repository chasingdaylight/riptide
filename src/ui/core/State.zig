//! The interface of one window: the box cache that keeps boxes across
//! frames, the animation and theme caches, the interaction state, and what
//! a build (`beginBuild` to `endBuild`) makes. The reference selects a state
//! and calls free functions; here they are its methods, some declared in
//! the files beside this one.
//!
//! After `UI_State`, `ui_state_alloc`, `ui_state_release`, the implicit
//! state accessors (per-frame info, event pumping and its helpers,
//! autocomplete, drag data, hovered strings, interaction keys,
//! `ui_kill_action`, `ui_box_from_key`) (`src/ui/ui_core.h`, `ui_core.c`),
//! commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games
//! Tools.

const std = @import("std");
const anim = @import("anim.zig");
const base = @import("base.zig");
const box_build = @import("box_build.zig");
const draw = @import("rstd").rgl.drawlist;
const event = @import("event.zig");
const focus = @import("focus.zig");
const fnt = @import("rstd").rgl.font.cache;
const frame = @import("frame.zig");
const interact = @import("interact.zig");
const key_mod = @import("key.zig");
const layout = @import("layout.zig");
const menu_items = @import("menu_items.zig");
const popup = @import("popup.zig");
const stack_api = @import("stack_api.zig");
const stacks_mod = @import("stacks.zig");
const tags = @import("tags.zig");
const theme_mod = @import("theme.zig");
const wm = @import("wm.zig");
const submenu_mod = @import("submenu.zig");
const Box = @import("Box.zig");

const Allocator = std.mem.Allocator;
const Key = key_mod.Key;
const PointF32 = base.PointF32;
const button_count = event.MouseButton.count;

const State = @This();

gpa: Allocator,
/// Lives as long as the state: boxes with keys, animation and theme nodes.
arena: std.heap.ArenaAllocator,
/// One per frame in turn; a frame's is reset at the end of the next frame.
build_arenas: [2]std.heap.ArenaAllocator,
build_index: u64 = 0,
/// Where text is laid out; without one, text has no size.
font_cache: ?*fnt.Cache,
/// The active key of a mouse button pressed outside the interface.
external_key: Key,

// the box cache
boxes: std.AutoHashMapUnmanaged(u64, *Box) = .empty,
free_boxes: std.ArrayList(*Box) = .empty,

anim_cache: anim.Cache = .{},
theme_cache: tags.ThemeCache = .{},

// what the build is doing
is_in_open_ctx_menu: bool = false,
autocomplete_string: []const u8 = "",
tooltip_can_overflow_window: bool = false,
tooltip_anchor_key: Key = .zero,
tags_key_stack: std.ArrayList(Key) = .empty,
/// A tags key's tags, for this build.
tags_cache: std.AutoHashMapUnmanaged(u64, []const []const u8) = .empty,

// what the build made
root: ?*Box = null,
tooltip_root: ?*Box = null,
ctx_menu_root: ?*Box = null,
default_nav_root_key: Key = .zero,
build_box_count: u64 = 0,
last_build_box_count: u64 = 0,
ctx_menu_touched_this_frame: bool = false,
is_animating: bool = false,

// what the build was given
input: frame.FrameInput = undefined,
output: frame.FrameOutput = .{},
icon_info: theme_mod.IconInfo = .{},
theme: theme_mod.Theme = .{},
animation_info: theme_mod.AnimationInfo = .{},
window: wm.Window = @fromBackingInt(0),
events: *event.EventList = undefined,
mouse: PointF32 = .zero,
animation_dt: f32 = 0,
default_animation_rate: f32 = 0,

// interaction
hot_box_key: Key = .zero,
active_box_key: [button_count]Key = @splat(.zero),
drop_hot_box_key: Key = .zero,
clipboard_copy_key: Key = .zero,
press_timestamp_history_us: [button_count][3]u64 = @splat(@splat(0)),
press_key_history: [button_count][3]Key = @splat(@splat(.zero)),
press_pos_history: [button_count][3]PointF32 = @splat(@splat(.zero)),
drag_start_mouse: PointF32 = .zero,
drag_state_arena: std.heap.ArenaAllocator,
drag_state_data: []u8 = &.{},
string_hover_arena: std.heap.ArenaAllocator,
string_hover_string: []const u8 = "",
string_hover_size: f32 = 0,
string_hover_fstrs: draw.FStrList = .empty,
string_hover_begin_us: u64 = 0,
string_hover_build_index: u64 = 0,
last_time_mousemoved_us: u64 = 0,

// tooltips
tooltip_open_t: f32 = 0,
tooltip_open: bool = false,

// context menus
ctx_menu_anchor_key: Key = .zero,
next_ctx_menu_anchor_key: Key = .zero,
ctx_menu_anchor_box_last_pos: PointF32 = .zero,
ctx_menu_anchor_off: PointF32 = .zero,
ctx_menu_open: bool = false,
next_ctx_menu_open: bool = false,
ctx_menu_open_t: f32 = 0,
ctx_menu_key: Key = .zero,
ctx_menu_changed: bool = false,
ctx_menu_items: menu_items.Items = .{},
submenu: submenu_mod.Submenu = .{},

stacks: stacks_mod.Stacks = .{},

/// `ui_state_alloc`; `font_cache`, if any, must outlive the state.
pub fn init(gpa: Allocator, font_cache: ?*fnt.Cache) State {
    return .{
        .gpa = gpa,
        .arena = .init(gpa),
        .build_arenas = .{ .init(gpa), .init(gpa) },
        .font_cache = font_cache,
        .external_key = Key.fromString(.zero, "###external_interaction_key###"),
        .drag_state_arena = .init(gpa),
        .string_hover_arena = .init(gpa),
    };
}

/// `ui_state_release`
pub fn deinit(self: *State) void {
    self.stacks.deinit(self.gpa);
    self.tags_key_stack.deinit(self.gpa);
    self.tags_cache.deinit(self.gpa);
    self.theme_cache.deinit(self.gpa);
    self.anim_cache.deinit(self.gpa);
    self.free_boxes.deinit(self.gpa);
    self.boxes.deinit(self.gpa);
    self.string_hover_arena.deinit();
    self.drag_state_arena.deinit();
    for (&self.build_arenas) |*a| a.deinit();
    self.arena.deinit();
    self.* = undefined;
}

// the methods in other files

pub const beginBuild = frame.beginBuild;
pub const endBuild = frame.endBuild;
pub const layoutRoot = layout.layoutRoot;

pub const buildBoxFromKey = box_build.buildBoxFromKey;
pub const activeSeedKey = box_build.activeSeedKey;
pub const buildBoxFromString = box_build.buildBoxFromString;
pub const buildBoxFromPrint = box_build.buildBoxFromPrint;
pub const equipDisplayString = box_build.equipDisplayString;
pub const equipDisplayFstrs = box_build.equipDisplayFstrs;
pub const equipFuzzyMatchRanges = box_build.equipFuzzyMatchRanges;
pub const equipDrawBucket = box_build.equipDrawBucket;
pub const equipCustomDraw = box_build.equipCustomDraw;
pub const equipCustomUnderdraw = box_build.equipCustomUnderdraw;
pub const textPosition = box_build.textPosition;
pub const charPosFromXy = box_build.charPosFromXy;
pub const spacer = box_build.spacer;

pub const signalFromBox = interact.signalFromBox;
pub const anim_ = anim.anim_;
pub const animate = anim.animate;

pub const isFocusHot = focus.isFocusHot;
pub const isFocusActive = focus.isFocusActive;
pub const isKeyAutoFocusActive = focus.isKeyAutoFocusActive;
pub const isKeyAutoFocusHot = focus.isKeyAutoFocusHot;
pub const setAutoFocusActiveKey = focus.setAutoFocusActiveKey;
pub const setAutoFocusHotKey = focus.setAutoFocusHotKey;

pub const tooltipBeginBase = popup.tooltipBeginBase;
pub const tooltipEndBase = popup.tooltipEndBase;
pub const tooltipBegin = popup.tooltipBegin;
pub const tooltipEnd = popup.tooltipEnd;
pub const ctxMenuOpen = popup.ctxMenuOpen;
pub const ctxMenuClose = popup.ctxMenuClose;
pub const beginCtxMenu = popup.beginCtxMenu;
pub const endCtxMenu = popup.endCtxMenu;
pub const ctxMenuIsOpen = popup.ctxMenuIsOpen;
pub const anyCtxMenuIsOpen = popup.anyCtxMenuIsOpen;
pub const submenuRow = submenu_mod.submenuRow;
pub const submenuIsOpen = submenu_mod.submenuIsOpen;
pub const beginSubmenu = submenu_mod.beginSubmenu;
pub const endSubmenu = submenu_mod.endSubmenu;
pub const rowBegin = popup.rowBegin;
pub const rowEnd = popup.rowEnd;
pub const columnBegin = popup.columnBegin;
pub const columnEnd = popup.columnEnd;
pub const namedRowBegin = popup.namedRowBegin;
pub const namedRowEnd = popup.namedRowEnd;
pub const namedColumnBegin = popup.namedColumnBegin;
pub const namedColumnEnd = popup.namedColumnEnd;

pub const topTagsKey = tags.topTagsKey;
pub const pushTag = tags.pushTag;
pub const popTag = tags.popTag;
pub const setNextTag = tags.setNextTag;
pub const pushTagPrint = tags.pushTagPrint;
pub const colorFromName = tags.colorFromName;
pub const hasColorName = tags.hasColorName;
pub const colorFromTagsKeyExtras = tags.colorFromTagsKeyExtras;
pub const colorFromTagsKeyName = tags.colorFromTagsKeyName;

pub const top = stack_api.top;
pub const bottom = stack_api.bottom;
pub const push = stack_api.push;
pub const pop = stack_api.pop;
pub const setNext = stack_api.setNext;
pub const pushRect = stack_api.pushRect;
pub const popRect = stack_api.popRect;
pub const setNextRect = stack_api.setNextRect;
pub const pushPrefSize = stack_api.pushPrefSize;
pub const popPrefSize = stack_api.popPrefSize;
pub const setNextPrefSize = stack_api.setNextPrefSize;
pub const pushCornerRadius = stack_api.pushCornerRadius;
pub const popCornerRadius = stack_api.popCornerRadius;
pub const topPxHeight = stack_api.topPxHeight;
pub const em = stack_api.em;

// per-frame info

/// This frame's arena (`ui_build_arena`); what is in it lasts until the
/// end of the next frame.
pub fn buildArena(self: *State) Allocator {
    return self.build_arenas[self.build_index % 2].allocator();
}

/// The root of the last build's tree (`ui_root_from_state`).
pub fn rootBox(self: *const State) ?*Box {
    return self.root;
}

/// Whether something still moves: build another frame (`ui_animating_from_state`).
pub fn animating(self: *const State) bool {
    return self.is_animating;
}

/// `ui_icon_font`
pub fn iconFont(self: *const State) ?fnt.Tag {
    return self.icon_info.icon_font;
}

/// `ui_icon_string_from_kind`
pub fn iconString(self: *const State, kind: theme_mod.IconKind) []const u8 {
    return self.icon_info.icon_kind_text_map.get(kind);
}

/// `ui_dt`
pub fn dt(self: *const State) f32 {
    return self.animation_dt;
}

// event pumping

/// The next event after `prev` (or the first) that the permissions on the
/// top of their stack let through (`ui_next_event`).
pub fn nextEvent(self: *State, prev: ?*event.EventNode) ?*event.EventNode {
    const perms = self.stacks.permission_flags.top();
    var n = self.events.next(prev);
    while (n) |node| : (n = self.events.next(node)) {
        if (allowed(node.v, perms)) return node;
    }
    return null;
}

fn allowed(v: event.Event, perms: event.PermissionFlags) bool {
    const p = event.permission;
    var good = true;
    const press_release = v.kind == .press or v.kind == .release;
    const button = event.MouseButton.fromKey(v.key);
    if (button) |b| {
        const need: event.PermissionFlags = switch (b) {
            .left => p.clicks_left,
            .middle => p.clicks_middle,
            .right => p.clicks_right,
        };
        if (press_release and perms & need == 0) good = false;
    }
    if (perms & p.scroll_x == 0 and v.kind == .scroll and (v.delta_2f32.x != 0 or v.modifiers == wm.modifier.shift)) good = false;
    if (perms & p.scroll_y == 0 and v.kind == .scroll and v.delta_2f32.y != 0 and v.modifiers == 0) good = false;
    const keyboard_kind = press_release or v.kind == .navigate or v.kind == .edit;
    if (keyboard_kind and button == null) {
        if (perms & p.keyboard == p.keyboard_secondary) {
            good = v.flags & event.event_flag.secondary != 0;
        } else if (perms & p.keyboard == 0) {
            good = false;
        }
    } else if (perms & p.text == 0 and v.kind == .text) {
        good = false;
    }
    return good;
}

/// `ui_eat_event`
pub fn eatEvent(self: *State, node: *event.EventNode) void {
    self.events.eat(node);
}

/// Eats a press of `key` with exactly `mods` (`ui_key_press`).
pub fn keyPress(self: *State, mods: wm.Modifiers, key: wm.Key) bool {
    return self.eatFirst(.press, mods, key);
}

/// `ui_key_release`
pub fn keyRelease(self: *State, mods: wm.Modifiers, key: wm.Key) bool {
    return self.eatFirst(.release, mods, key);
}

fn eatFirst(self: *State, kind: event.EventKind, mods: wm.Modifiers, key: wm.Key) bool {
    var it: ?*event.EventNode = null;
    while (self.nextEvent(it)) |n| {
        it = n;
        if (n.v.kind == kind and n.v.key == key and n.v.modifiers == mods) {
            self.eatEvent(n);
            return true;
        }
    }
    return false;
}

/// Eats text that is `character` alone (`ui_text`).
pub fn text(self: *State, character: u21) bool {
    var buf: [4]u8 = undefined;
    const len = std.unicode.utf8Encode(character, &buf) catch return false;
    var it: ?*event.EventNode = null;
    while (self.nextEvent(it)) |n| {
        it = n;
        if (n.v.kind == .text and std.mem.eql(u8, n.v.string, buf[0..len])) {
            self.eatEvent(n);
            return true;
        }
    }
    return false;
}

/// Eats a press of `slot` (`ui_slot_press`).
pub fn slotPress(self: *State, slot: event.ActionSlot) bool {
    var it: ?*event.EventNode = null;
    while (self.nextEvent(it)) |n| {
        it = n;
        if (n.v.kind == .press and n.v.slot == slot) {
            self.eatEvent(n);
            return true;
        }
    }
    return false;
}

// autocomplete

/// `ui_set_autocomplete_string`
pub fn setAutocompleteString(self: *State, string: []const u8) Allocator.Error!void {
    self.autocomplete_string = try self.buildArena().dupe(u8, string);
}

/// `ui_autocomplete_string`
pub fn autocompleteString(self: *const State) []const u8 {
    return self.autocomplete_string;
}

/// Takes the autocomplete string, leaving none (`ui_autocomplete`).
pub fn autocomplete(self: *State) []const u8 {
    defer self.autocomplete_string = "";
    return self.autocomplete_string;
}

// drag data

/// `ui_drag_start_mouse`
pub fn dragStartMouse(self: *const State) PointF32 {
    return self.drag_start_mouse;
}

/// `ui_drag_delta`
pub fn dragDelta(self: *const State) PointF32 {
    return self.mouse.sub(self.drag_start_mouse);
}

/// Keeps a copy of `data` until the next store (`ui_store_drag_data`).
pub fn storeDragData(self: *State, data: []const u8) Allocator.Error!void {
    _ = self.drag_state_arena.reset(.retain_capacity);
    self.drag_state_data = try self.drag_state_arena.allocator().dupe(u8, data);
}

/// The stored data, zeroes of `min_size` first if it is shorter
/// (`ui_get_drag_data`).
pub fn dragData(self: *State, min_size: usize) Allocator.Error![]u8 {
    if (self.drag_state_data.len < min_size) {
        _ = self.drag_state_arena.reset(.retain_capacity);
        const d = try self.drag_state_arena.allocator().alloc(u8, min_size);
        @memset(d, 0);
        self.drag_state_data = d;
    }
    return self.drag_state_data;
}

// hovered strings

/// Truncated text has been hovered long enough to show it whole
/// (`ui_string_hover_active`).
pub fn stringHoverActive(self: *const State) bool {
    return self.build_index > 0 and self.string_hover_build_index + 1 >= self.build_index and
        self.input.now_us >= self.string_hover_begin_us + 500000;
}

/// `ui_string_hover_begin_time_us`
pub fn stringHoverBeginTimeUs(self: *const State) u64 {
    return self.string_hover_begin_us;
}

/// The hovered text's pieces, copied (`ui_string_hover_fstrs`).
pub fn stringHoverFstrs(self: *const State, arena: Allocator) Allocator.Error!draw.FStrList {
    return self.string_hover_fstrs.copy(arena);
}

// interaction keys

/// `ui_hot_key`
pub fn hotKey(self: *const State) Key {
    return self.hot_box_key;
}

/// `ui_active_key`
pub fn activeKey(self: *const State, button: event.MouseButton) Key {
    return self.active_box_key[button.index()];
}

/// `ui_drop_hot_key`
pub fn dropHotKey(self: *const State) Key {
    return self.drop_hot_box_key;
}

/// Forgets every active box (`ui_kill_action`).
pub fn killAction(self: *State) void {
    self.active_box_key = @splat(.zero);
}

/// The box with `key` in the cache, built this frame or the last
/// (`ui_box_from_key`); none for the zero key.
pub fn boxFromKey(self: *const State, key: Key) ?*Box {
    if (key.isZero()) return null;
    return self.boxes.get(key.v);
}
