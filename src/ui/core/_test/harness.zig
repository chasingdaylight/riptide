//! Test helpers: a state with a window of 400 by 300 pixels unless set,
//! frames 16 ms apart, and events pushed for the next frame.

const std = @import("std");
const core = @import("../__root__.zig");
const font = @import("rstd").rgl.font.cache;

const testing = std.testing;
const PointF32 = @import("rstd").rgl.geometry.PointF32;

pub const frame_us: u64 = 16000;

pub const Harness = struct {
    state: core.State,
    events_arena: std.heap.ArenaAllocator,
    events: core.EventList = .empty,
    now_us: u64 = 1000000,
    mouse: PointF32 = .{ .x = -100, .y = -100 },
    buttons: [3]bool = @splat(false),
    theme: core.Theme = .{},
    icon_info: core.IconInfo = .{},
    clipboard: ?[]const u8 = null,
    input: core.FrameInput = undefined,
    /// The window's client size.
    size: PointF32 = .{ .x = 400, .y = 300 },

    pub fn init(cache: ?*font.Cache) Harness {
        return .{ .state = .init(testing.allocator, cache), .events_arena = .init(testing.allocator) };
    }

    pub fn deinit(self: *Harness) void {
        self.state.deinit();
        self.events_arena.deinit();
    }

    /// Queues an event for the next frame, at the frame's time and mouse.
    pub fn push(self: *Harness, ev: core.Event) !void {
        var e = ev;
        if (e.timestamp_us == 0) e.timestamp_us = self.now_us;
        if (e.pos.x == 0 and e.pos.y == 0) e.pos = self.mouse;
        _ = try self.events.push(self.events_arena.allocator(), e);
    }

    pub fn moveMouse(self: *Harness, x: f32, y: f32) !void {
        self.mouse = .{ .x = x, .y = y };
        try self.push(.{ .kind = .mouse_move });
    }

    pub fn press(self: *Harness, button: core.MouseButton) !void {
        self.buttons[button.index()] = true;
        try self.push(.{ .kind = .press, .key = button.key() });
    }

    pub fn release(self: *Harness, button: core.MouseButton) !void {
        self.buttons[button.index()] = false;
        try self.push(.{ .kind = .release, .key = button.key() });
    }

    pub fn begin(self: *Harness) !*core.State {
        self.input = .{
            .window = @fromBackingInt(1),
            .events = &self.events,
            .theme = self.theme,
            .icon_info = self.icon_info,
            .animation_info = .{
                .hot_animation_rate = 0.5,
                .active_animation_rate = 0.5,
                .focus_animation_rate = 0.5,
                .tooltip_animation_rate = 0.5,
                .menu_animation_rate = 0.5,
                .scroll_animation_rate = 0.5,
            },
            .animation_dt = 1.0 / 60.0,
            .client_rect = .{ .max = self.size },
            .mouse = self.mouse,
            .mouse_buttons_down = self.buttons,
            .now_us = self.now_us,
            .clipboard_text = self.clipboard,
        };
        try self.state.beginBuild(self.input);
        return &self.state;
    }

    /// Ends the frame; the events go and the clock moves on.
    pub fn end(self: *Harness) !void {
        try self.state.endBuild();
        self.events = .empty;
        _ = self.events_arena.reset(.retain_capacity);
        self.now_us += frame_us;
    }
};

pub fn expectRect(expected: [4]f32, box: *const core.Box) !void {
    const r = box.rect;
    testing.expectEqual(expected, [4]f32{ r.min.x, r.min.y, r.max.x, r.max.y }) catch |err| {
        std.debug.print("rect of {s}\n", .{box.string});
        return err;
    };
}

/// The first box under `root`, itself included, keyed by `string` under
/// its nearest keyed ancestor, as `buildBoxFromString` keys it.
pub fn findKey(root: *core.Box, string: []const u8) ?*core.Box {
    var it: ?*core.Box = root;
    while (it) |b| : (it = b.recDfPre(root).next) {
        var seed: core.Key = .zero;
        var p = b.parent;
        while (p) |a| : (p = a.parent) if (!a.key.isZero()) {
            seed = a.key;
            break;
        };
        if (b.key.eql(.fromString(seed, string))) return b;
    }
    return null;
}

/// The first box under `root`, itself included, whose string ends with
/// `suffix`.
pub fn findSuffix(root: *core.Box, suffix: []const u8) ?*core.Box {
    var it: ?*core.Box = root;
    while (it) |b| : (it = b.recDfPre(root).next) {
        if (std.mem.endsWith(u8, b.string, suffix)) return b;
    }
    return null;
}

/// The first box under `root`, itself included, with the string `string`.
pub fn findString(root: *core.Box, string: []const u8) ?*core.Box {
    var it: ?*core.Box = root;
    while (it) |b| : (it = b.recDfPre(root).next) {
        if (std.mem.eql(u8, b.string, string)) return b;
    }
    return null;
}
