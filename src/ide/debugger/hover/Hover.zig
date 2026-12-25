//! The value hover's state between frames: the expression the mouse
//! rests on, when it was first and last set, where its table floats, and
//! whether that table has the keyboard. Ported from the RAD Debugger's
//! hover evaluation (`rd_set_hover_eval` and `hover_eval_is_open` of
//! `rd_window_frame`, `src/raddbg/raddbg_core.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const ui = @import("../../../ui/__root__.zig");
const viz_views = @import("../viz_views/__root__.zig");

const Allocator = std.mem.Allocator;
const PointF32 = ui.core.PointF32;
const States = ui.panels.View.States;

const Hover = @This();

/// How long the mouse rests on an expression before its value shows.
pub const open_delay_us: u64 = 400_000;

/// The ID the floating table's state and expansions are kept by, which
/// no tab has.
pub const tab_id: u64 = std.math.maxInt(u64) - 1;

gpa: Allocator,
/// The expression; empty for none.
string: std.ArrayList(u8) = .empty,
first_us: u64 = 0,
last_us: u64 = 0,
/// The table's top left, in the window.
spawn: PointF32 = .{ .x = 0, .y = 0 },
/// The table was pressed: it has the keyboard, and stays open.
focused: bool = false,
/// The floating table's own state, as a tab's.
states: States,
/// What a view the hover is (a bitmap, a color) keeps.
view_slot: viz_views.Slot = .{},
/// Set when the expression changes, for its table to begin anew.
changed: bool = false,
/// The table was built this frame: the language server's hover box waits.
shown: bool = false,
/// Set or kept in this frame.
recent: bool = false,
/// Set or kept in the last frame: the mouse was there a frame ago, however
/// long that frame took.
was_recent: bool = false,
/// The expression the mouse is on in a text in the last frame, shown or
/// not, for Toggle Watch Expression At Mouse.
at_mouse: std.ArrayList(u8) = .empty,

pub fn init(gpa: Allocator) Hover {
    return .{ .gpa = gpa, .states = .init(gpa) };
}

pub fn deinit(self: *Hover) void {
    self.string.deinit(self.gpa);
    self.at_mouse.deinit(self.gpa);
    self.states.deinit();
}

/// `rd_set_hover_eval`: the mouse rests on `string`, its table to float
/// at `pos`; nothing while a mouse button is held, or twice in a frame.
pub fn set(self: *Hover, now_us: u64, button_held: bool, pos: PointF32, string: []const u8) Allocator.Error!void {
    if (button_held or self.last_us >= now_us) return;
    if (!std.mem.eql(u8, self.string.items, string)) {
        self.first_us = now_us;
        self.string.clearRetainingCapacity();
        try self.string.appendSlice(self.gpa, string);
        self.focused = false;
        self.changed = true;
    }
    self.spawn = pos;
    self.last_us = now_us;
    self.recent = true;
}

/// `hover_eval_is_open`: the mouse rested long enough, and was there in
/// the last frame or has not left for longer than the delay; never while
/// `popup_open`.
pub fn isOpen(self: *const Hover, now_us: u64, popup_open: bool) bool {
    return !popup_open and self.string.items.len != 0 and
        self.first_us + open_delay_us < self.last_us and
        (self.was_recent or now_us -| self.last_us < open_delay_us);
}

/// Frames go on while the table waits to open.
pub fn waiting(self: *const Hover, now_us: u64) bool {
    return self.string.items.len != 0 and
        self.last_us < self.first_us + open_delay_us and
        (self.was_recent or now_us -| self.last_us < open_delay_us * 2);
}

/// A frame begins: what the last one set or kept is a frame old.
pub fn nextFrame(self: *Hover) void {
    self.was_recent = self.recent;
    self.recent = false;
    self.at_mouse.clearRetainingCapacity();
}

/// The mouse is over the table, or it has the keyboard: it stays open.
pub fn keep(self: *Hover, now_us: u64) void {
    self.last_us = now_us;
    self.recent = true;
}

/// The mouse is on `string` in a text in this frame.
pub fn setAtMouse(self: *Hover, string: []const u8) Allocator.Error!void {
    self.at_mouse.clearRetainingCapacity();
    try self.at_mouse.appendSlice(self.gpa, string);
}

/// The expression the mouse was on in the last frame, if any.
pub fn atMouse(self: *const Hover) ?[]const u8 {
    return if (self.at_mouse.items.len == 0) null else self.at_mouse.items;
}

/// A press outside the table, or Escape: the hover ends.
pub fn clear(self: *Hover) void {
    self.string.clearRetainingCapacity();
    self.focused = false;
}
