//! Animation: values by key that move toward a target a fraction each
//! frame, and the end of a build's animation of every box's interaction
//! states, positions and view offsets, the theme's colors and the menus.
//!
//! After `UI_AnimParams`, `UI_AnimNode`, `ui_anim_` and `ui_anim`
//! (`src/ui/ui_core.h`, `ui_core.c`) and the "animate" part of
//! `ui_end_build`, commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright
//! (c) Epic Games Tools.

const std = @import("std");
const base = @import("base.zig");
const key_mod = @import("key.zig");
const pool = @import("pool.zig");
const Box = @import("Box.zig");
const State = @import("State.zig");

const Allocator = std.mem.Allocator;
const Key = key_mod.Key;
const flag = Box.flag;

/// `UI_AnimParams`
pub const AnimParams = struct {
    initial: f32 = 0,
    target: f32,
    /// The fraction of the way to the target moved each frame.
    rate: f32,
    /// Closer than this, the value is the target; 0 is 0.005.
    epsilon: f32 = 0,
    /// Start again from `initial`.
    reset: bool = false,
};

/// `UI_AnimNode`
pub const AnimNode = struct {
    first_touched_build_index: u64 = 0,
    last_touched_build_index: u64 = 0,
    key: Key,
    params: AnimParams,
    current: f32,
};

/// The animated values, by key.
pub const Cache = pool.Pool(AnimNode, "last_touched_build_index");

/// The value of `key` this frame, made at `params.initial` on first use;
/// `params` replace those it had (`ui_anim_`).
pub fn anim_(self: *State, key: Key, params: AnimParams) Allocator.Error!f32 {
    const cache = &self.anim_cache;
    const node = cache.nodes.get(key.v) orelse node: {
        try cache.nodes.ensureUnusedCapacity(self.gpa, 1);
        const n = cache.free.pop() orelse try self.arena.allocator().create(AnimNode);
        n.* = .{ .first_touched_build_index = self.build_index, .key = key, .params = params, .current = params.initial };
        cache.nodes.putAssumeCapacityNoClobber(key.v, n);
        break :node n;
    };
    node.last_touched_build_index = self.build_index;
    if (params.reset) node.current = params.initial;
    node.params = params;
    if (node.params.epsilon == 0) node.params.epsilon = 0.005;
    if (node.params.rate == 1 or @abs(node.current - node.params.target) < @abs(node.params.epsilon)) {
        node.current = node.params.target;
    }
    return node.current;
}

pub const AnimOptions = struct {
    initial: f32 = 0,
    /// Null: the state's default rate, 60 per second.
    rate: ?f32 = null,
    epsilon: f32 = 0,
    reset: bool = false,
};

/// `key`'s value moving toward `target` (`ui_anim`).
pub fn animate(self: *State, key: Key, target: f32, opts: AnimOptions) Allocator.Error!f32 {
    return anim_(self, key, .{
        .initial = opts.initial,
        .target = target,
        .rate = opts.rate orelse self.default_animation_rate,
        .epsilon = opts.epsilon,
        .reset = opts.reset,
    });
}

/// Moves every animated value a frame on, and notes whether any still
/// moves (the "animate" part of `ui_end_build`).
pub fn animateFrame(self: *State) void {
    var anims = self.anim_cache.nodes.valueIterator();
    while (anims.next()) |np| {
        const n = np.*;
        n.current += (n.params.target - n.current) * n.params.rate;
        self.is_animating = self.is_animating or @abs(n.params.target - n.current) > n.params.epsilon;
    }

    const fast_rate = self.default_animation_rate;
    const slow_rate = 1 - std.math.pow(f32, 2, -30 * self.animation_dt);
    var colors = self.theme_cache.nodes.valueIterator();
    while (colors.next()) |np| {
        const n = np.*;
        var cur = n.current_rgba.toArray();
        const tgt = n.target_rgba.toArray();
        for (&cur, tgt) |*c, t| {
            toward(c, t, slow_rate, 0.001);
            self.is_animating = self.is_animating or c.* != t;
        }
        n.current_rgba = .fromArray(cur);
    }

    const info = self.animation_info;
    approach(self, &self.ctx_menu_open_t, self.ctx_menu_open, info.menu_animation_rate);
    approach(self, &self.tooltip_open_t, self.tooltip_open, info.tooltip_animation_rate);

    var boxes = self.boxes.valueIterator();
    while (boxes.next()) |bp| animateBox(self, bp.*, fast_rate, slow_rate);
}

/// A menu's or tooltip's openness toward open or shut.
fn approach(self: *State, t: *f32, open: bool, rate: f32) void {
    const target: f32 = if (open) 1 else 0;
    toward(t, target, rate, 0.01);
    self.is_animating = self.is_animating or t.* != target;
}

fn animateBox(self: *State, box: *Box, fast_rate: f32, slow_rate: f32) void {
    const k = box.key;
    const is_hot = k.eql(self.hot_box_key) or k.eql(self.drop_hot_box_key);
    const is_active = k.eql(self.active_box_key[0]);
    const is_disabled = box.has(flag.disabled) and (box.first_disabled_build_index + 2 < self.build_index or
        box.first_touched_build_index == box.first_disabled_build_index);
    const is_focus_hot = box.has(flag.focus_hot) and !box.has(flag.focus_hot_disabled);
    const is_focus_active = box.has(flag.focus_active) and !box.has(flag.focus_active_disabled);
    const is_focus_active_disabled = box.has(flag.focus_active_disabled);
    const info = self.animation_info;

    var moving = false;
    moving = moving or @abs(f(is_hot) - box.hot_t) > 0.01;
    moving = moving or @abs(f(is_active) - box.active_t) > 0.01;
    moving = moving or @abs(f(is_disabled) - box.disabled_t) > 0.01;
    moving = moving or @abs(f(is_focus_hot) - box.focus_hot_t) > 0.01;
    moving = moving or @abs(f(is_focus_active) - box.focus_active_t) > 0.01;
    moving = moving or @abs(f(is_focus_active_disabled) - box.focus_active_disabled_t) > 0.01;
    moving = moving or @abs(box.view_off_target.x - box.view_off.x) > 0.5;
    moving = moving or @abs(box.view_off_target.y - box.view_off.y) > 0.5;
    if (box.has(flag.animate_pos_x)) moving = moving or @abs(box.fixed_position_animated.x - box.fixed_position.x) > 0.5;
    if (box.has(flag.animate_pos_y)) moving = moving or @abs(box.fixed_position_animated.y - box.fixed_position.y) > 0.5;
    self.is_animating = self.is_animating or moving;

    toward(&box.hot_t, f(is_hot), info.hot_animation_rate, 0.01);
    if (is_active) box.active_t = 1 else toward(&box.active_t, 0, info.active_animation_rate, 0.01);
    toward(&box.disabled_t, f(is_disabled), slow_rate, 0.01);
    toward(&box.focus_hot_t, f(is_focus_hot), info.focus_animation_rate, 0.01);
    toward(&box.focus_active_t, f(is_focus_active), info.focus_animation_rate, 0.01);
    toward(&box.focus_active_disabled_t, f(is_focus_active_disabled), info.focus_animation_rate, 0.01);

    const pa = &box.fixed_position_animated;
    const pf = box.fixed_position;
    pa.x += fast_rate * (pf.x - pa.x);
    pa.y += fast_rate * (pf.y - pa.y);
    if (@abs(pf.x - pa.x) < 1) pa.x = pf.x;
    if (@abs(pf.y - pa.y) < 1) pa.y = pf.y;

    clampView(box);

    const vo = &box.view_off;
    const vt = box.view_off_target;
    vo.x += info.scroll_animation_rate * (vt.x - vo.x);
    vo.y += info.scroll_animation_rate * (vt.y - vo.y);
    if (@abs(vo.x - vt.x) < 2) vo.x = vt.x;
    if (@abs(vo.y - vt.y) < 2) vo.y = vt.y;
}

/// The view's target kept within what its contents allow, on the axes it
/// clamps.
pub fn clampView(box: *Box) void {
    if (!box.has(flag.view_clamp)) return;
    const max_x = @max(0, box.view_bounds.x - box.fixed_size.x);
    const max_y = @max(0, box.view_bounds.y - box.fixed_size.y);
    if (box.has(flag.view_clamp_x)) box.view_off_target.x = base.clamp(0, box.view_off_target.x, max_x);
    if (box.has(flag.view_clamp_y)) box.view_off_target.y = base.clamp(0, box.view_off_target.y, max_y);
}

/// `t` a frame on toward `target`, and at it once within `settled`, where
/// the reference goes on moving it by amounts too small to see: a value at
/// rest stays the same, so that a frame of it draws nothing new.
fn toward(t: *f32, target: f32, rate: f32, settled: f32) void {
    t.* += rate * (target - t.*);
    if (@abs(target - t.*) <= settled) t.* = target;
}

fn f(b: bool) f32 {
    return if (b) 1 else 0;
}
