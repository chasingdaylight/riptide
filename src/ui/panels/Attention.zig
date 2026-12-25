//! The tab that waits to be looked at: something came up in it without its
//! taking the focus, so it pulses in the theme's `pop` color until the
//! user goes to it. Not in the reference, where what comes up takes the
//! focus.

const std = @import("std");
const core = @import("../core/__root__.zig");
const Panel = @import("Panel.zig");
const Tree = @import("Tree.zig");

const State = core.State;
const flag = core.box_flag;

const Attention = @This();

/// How long a pulse takes, and how often it is drawn while it goes on.
pub const period_us = 1_400_000;
pub const step_us = 33_000;

/// The tab, by ID; 0 for none.
tab: Panel.Id = 0,
/// When it was first drawn pulsing.
since_us: ?u64 = null,
/// Whether the last build drew it, and so wants another in `step_us`.
drawn: bool = false,

/// Has the tab `id` pulse, in place of the one before.
pub fn call(self: *Attention, id: Panel.Id) void {
    if (self.tab != id) self.* = .{ .tab = id };
}

/// Ends once the tab has the focus, or is gone; before a build.
pub fn beginFrame(self: *Attention, tree: *Tree) void {
    self.drawn = false;
    if (self.tab == 0) return;
    const focused = if (tree.focused.selected_tab) |t| t.id == self.tab else false;
    if (focused or tree.tabFromId(self.tab) == null) self.* = .{};
}

/// How far into its color the tab is at `now_us`: from 0 up to 1 and back
/// in each period.
pub fn strength(self: *const Attention, now_us: u64) f32 {
    const t: f32 = @floatFromInt((now_us -| (self.since_us orelse now_us)) % period_us);
    return 0.5 - 0.5 * @cos(t / period_us * std.math.tau);
}

/// Colors the tab `id`'s box, the parent on the stacks and `size` large, if
/// it is the one; after what the box holds, as later boxes are drawn first.
pub fn draw(self: *Attention, ui: *State, id: Panel.Id, size: core.PointF32) core.Error!void {
    if (self.tab != id) return;
    const now = ui.input.now_us;
    if (self.since_us == null) self.since_us = now;
    self.drawn = true;
    _ = try ui.pushTag(".");
    defer _ = ui.popTag();
    _ = try ui.pushTag("pop");
    defer _ = ui.popTag();
    _ = try ui.setNext(.pref_width, .px(size.x, 1));
    _ = try ui.setNext(.pref_height, .px(size.y, 1));
    _ = try ui.setNext(.transparency, 1 - self.strength(now));
    _ = try ui.buildBoxFromString(flag.draw_background | flag.floating, "###attention");
}
