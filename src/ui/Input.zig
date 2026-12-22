//! What a window gathers between two frames for the interface: the events,
//! and what the reference asks the window manager at the frame's start,
//! kept from the events themselves: where the mouse is, the buttons held
//! and the focus. Platform code pushes the events; `frame` makes them a
//! build's `FrameInput`, and `endFrame` lets them go.

const std = @import("std");
const core = @import("core/__root__.zig");

const Allocator = std.mem.Allocator;
const PointF32 = core.PointF32;

const Input = @This();

/// Where the mouse is while it is in no window (the reference's `ui_begin_build`).
pub const nowhere: PointF32 = .{ .x = -100, .y = -100 };

events_arena: std.heap.ArenaAllocator,
events: core.EventList = .empty,
mouse: PointF32 = nowhere,
buttons: [core.MouseButton.count]bool = @splat(false),
/// The modifier keys held, as their presses and releases came; the
/// window adds them to those Windows says are held.
modifiers: core.wm.Modifiers = 0,
focused: bool = false,

pub fn init(gpa: Allocator) Input {
    return .{ .events_arena = .init(gpa) };
}

pub fn deinit(self: *Input) void {
    self.events_arena.deinit();
    self.* = undefined;
}

/// Queues `ev` for the next frame; a mouse event moves the mouse there,
/// and a button's or a modifier key's press or release holds or lets it go.
pub fn push(self: *Input, ev: core.Event) Allocator.Error!void {
    _ = try self.events.push(self.events_arena.allocator(), ev);
    switch (ev.kind) {
        .mouse_move => self.mouse = ev.pos,
        .press, .release => if (core.MouseButton.fromKey(ev.key)) |b| {
            self.mouse = ev.pos;
            self.buttons[b.index()] = ev.kind == .press;
        } else if (ev.key) |k| {
            const bit: core.wm.Modifiers = switch (k) {
                .ctrl => core.wm.modifier.ctrl,
                .shift => core.wm.modifier.shift,
                .alt => core.wm.modifier.alt,
                else => 0,
            };
            if (ev.kind == .press) self.modifiers |= bit else self.modifiers &= ~bit;
        },
        else => {},
    }
}

/// The window gained or lost the keyboard; losing it lets every button and
/// modifier go.
pub fn setFocused(self: *Input, focused: bool) void {
    self.focused = focused;
    if (!focused) {
        self.buttons = @splat(false);
        self.modifiers = 0;
    }
}

/// Whether anything is queued for the next frame.
pub fn pending(self: *const Input) bool {
    return self.events.nodes.items.len > 0;
}

/// What a frame is given besides the events: the frame's own parameters.
pub const Frame = struct {
    window: core.wm.Window,
    client_rect: core.Bounds,
    now_us: u64,
    /// Seconds a frame stands for (the reference's `frame_dt`).
    dt: f32,
    modifiers: core.wm.Modifiers = 0,
    double_click_time: f32 = 0.5,
    theme: core.Theme = .{},
    animation_info: core.AnimationInfo = .{},
    icon_info: core.IconInfo = .{},
    /// The clipboard's text, when an event pastes.
    clipboard_text: ?[]const u8 = null,
};

/// The build's input: `f` and what was gathered. The events must stay
/// until the build ends.
pub fn frame(self: *Input, f: Frame) core.FrameInput {
    return .{
        .window = f.window,
        .events = &self.events,
        .icon_info = f.icon_info,
        .theme = f.theme,
        .animation_info = f.animation_info,
        .real_dt = f.dt,
        .animation_dt = f.dt,
        .client_rect = f.client_rect,
        .mouse = self.mouse,
        .window_focused = self.focused,
        .modifiers = f.modifiers,
        .mouse_buttons_down = self.buttons,
        .double_click_time = f.double_click_time,
        .now_us = f.now_us,
        .clipboard_text = f.clipboard_text,
    };
}

/// The RAD Debugger's rates for a frame of `dt` seconds with every
/// animation on (`rd_frame`, `src/raddbg/raddbg_core.c`, d33d0a49).
pub fn animationInfo(dt: f32) core.AnimationInfo {
    const rate = struct {
        fn of(speed: f32, t: f32) f32 {
            return 1 - std.math.pow(f32, 2, -speed * t);
        }
    }.of;
    return .{
        .hot_animation_rate = rate(60, dt),
        .active_animation_rate = rate(60, dt),
        .focus_animation_rate = 1,
        .tooltip_animation_rate = rate(60, dt),
        .menu_animation_rate = rate(70, dt),
        .scroll_animation_rate = rate(60, dt),
    };
}

/// Drops the events the last build was given.
pub fn endFrame(self: *Input) void {
    self.events = .empty;
    _ = self.events_arena.reset(.retain_capacity);
}
