//! The interface's events: presses, releases, text, navigation and edits,
//! mouse moves, scrolls and dropped files, in a list the build eats from.
//! An eaten event stays in the list, marked, where the reference unlinks it.
//!
//! After `UI_MouseButtonKind`, `UI_PermissionFlags`, `UI_EventKind`,
//! `UI_EventActionSlot`, `UI_EventFlags`, `UI_EventDeltaUnit`, `UI_Event`,
//! `UI_EventNode`, `UI_EventList`, `ui_event_list_push` and
//! `ui_eat_event_node` (`src/ui/ui_core.h`, `ui_core.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const base = @import("base.zig");
const wm = @import("wm.zig");

const Allocator = std.mem.Allocator;
const PointF32 = base.PointF32;
pub const PointI32 = @import("rstd").rgl.geometry.PointI32;

/// `UI_MouseButtonKind`
pub const MouseButton = enum(u2) {
    left,
    middle,
    right,

    pub const count = 3;

    /// The button a key stands for, if any.
    pub fn fromKey(k_opt: ?wm.Key) ?MouseButton {
        const k = k_opt orelse return null;
        return switch (k) {
            .left_mouse_button => .left,
            .middle_mouse_button => .middle,
            .right_mouse_button => .right,
            else => null,
        };
    }

    pub fn key(self: MouseButton) wm.Key {
        return switch (self) {
            .left => .left_mouse_button,
            .middle => .middle_mouse_button,
            .right => .right_mouse_button,
        };
    }

    pub fn index(self: MouseButton) u2 {
        return @backingInt(self);
    }
};

/// Which events a part of the interface may take (`UI_PermissionFlags`).
pub const PermissionFlags = u32;
pub const permission = struct {
    pub const clicks_left: PermissionFlags = 1 << 0;
    pub const clicks_middle: PermissionFlags = 1 << 1;
    pub const clicks_right: PermissionFlags = 1 << 2;
    pub const scroll_x: PermissionFlags = 1 << 3;
    pub const scroll_y: PermissionFlags = 1 << 4;
    pub const keyboard_primary: PermissionFlags = 1 << 5;
    pub const keyboard_secondary: PermissionFlags = 1 << 6;
    pub const text: PermissionFlags = 1 << 7;
    pub const keyboard: PermissionFlags = keyboard_primary | keyboard_secondary;
    pub const clicks: PermissionFlags = clicks_left | clicks_middle | clicks_right;
    pub const all: PermissionFlags = 0xffffffff;
};

/// `UI_EventKind`
pub const EventKind = enum {
    press,
    release,
    text,
    navigate,
    edit,
    mouse_move,
    scroll,
    file_drop,
};

/// What an event asks for, beside its key (`UI_EventActionSlot`).
pub const ActionSlot = enum {
    accept,
    cancel,
    edit,
    focus_menu,
    lock,
    unlock,
    toggle_lock,
};

/// `UI_EventFlags`
pub const EventFlags = u32;
pub const event_flag = struct {
    pub const keep_mark: EventFlags = 1 << 0;
    pub const delete: EventFlags = 1 << 1;
    pub const copy: EventFlags = 1 << 2;
    pub const paste: EventFlags = 1 << 3;
    pub const zero_delta_on_select: EventFlags = 1 << 4;
    pub const pick_select_side: EventFlags = 1 << 5;
    pub const cap_at_line: EventFlags = 1 << 6;
    pub const explicit_directional: EventFlags = 1 << 7;
    pub const reorder: EventFlags = 1 << 8;
    pub const secondary: EventFlags = 1 << 9;
};

/// What a navigation or edit's delta counts (`UI_EventDeltaUnit`).
pub const DeltaUnit = enum { char, word, line, page, whole };

/// `UI_Event`
pub const Event = struct {
    kind: EventKind,
    slot: ?ActionSlot = null,
    flags: EventFlags = 0,
    delta_unit: ?DeltaUnit = null,
    key: ?wm.Key = null,
    modifiers: wm.Modifiers = 0,
    /// The key as the window system told of it, where it did.
    native: ?wm.NativeKey = null,
    /// A press repeated while its key is held (`WM_Event.is_repeat`).
    is_repeat: bool = false,
    /// UTF-8 text typed or pasted.
    string: []const u8 = "",
    /// Dropped files.
    paths: []const []const u8 = &.{},
    /// The mouse, in the window's client pixels.
    pos: PointF32 = .zero,
    delta_2f32: PointF32 = .zero,
    delta_2s32: PointI32 = .zero,
    timestamp_us: u64 = 0,
};

/// `UI_EventNode`
pub const EventNode = struct {
    v: Event,
    eaten: bool = false,
};

/// `UI_EventList`. `count` is the events not eaten.
pub const EventList = struct {
    nodes: std.ArrayList(EventNode) = .empty,
    count: usize = 0,

    pub const empty: EventList = .{};

    /// `v` with its string copied (`ui_event_list_push`). The nodes move
    /// when the list grows: push nothing while the build reads the list.
    pub fn push(self: *EventList, arena: Allocator, v: Event) Allocator.Error!*EventNode {
        var e = v;
        e.string = try arena.dupe(u8, v.string);
        try self.nodes.append(arena, .{ .v = e });
        self.count += 1;
        return &self.nodes.items[self.nodes.items.len - 1];
    }

    /// `ui_eat_event_node`
    pub fn eat(self: *EventList, node: *EventNode) void {
        if (node.eaten) return;
        node.eaten = true;
        self.count -= 1;
    }

    /// The first event not eaten after `prev`, or from the start.
    pub fn next(self: *EventList, prev: ?*EventNode) ?*EventNode {
        const items = self.nodes.items;
        var i: usize = if (prev) |p| indexOf(items, p) + 1 else 0;
        while (i < items.len) : (i += 1) {
            if (!items[i].eaten) return &items[i];
        }
        return null;
    }

    /// Panics on a node of another list: a caller's bug.
    fn indexOf(items: []EventNode, node: *EventNode) usize {
        const start = @intFromPtr(items.ptr);
        const at = @intFromPtr(node);
        if (at < start or at >= start + items.len * @sizeOf(EventNode)) @panic("event node of another list");
        return (at - start) / @sizeOf(EventNode);
    }
};
