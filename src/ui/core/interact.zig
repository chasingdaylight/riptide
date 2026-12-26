//! Interaction: the signal of a box from this frame's events and the mouse,
//! which also makes it hot, active, the drop target or the focus.
//!
//! After `ui_signal_from_box` (`src/ui/ui_core.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const anim = @import("anim.zig");
const base = @import("base.zig");
const event = @import("event.zig");
const fnt = @import("rstd").rgl.font.cache;
const focus = @import("focus.zig");
const key_mod = @import("key.zig");
const signal = @import("signal.zig");
const wm = @import("wm.zig");
const Box = @import("Box.zig");
const State = @import("State.zig");

const Key = key_mod.Key;
const MouseButton = event.MouseButton;
const Signal = signal.Signal;
const flag = Box.flag;
const sf = signal.signal_flag;

/// What happened to `box` this frame; eats the events it takes
/// (`ui_signal_from_box`).
pub fn signalFromBox(self: *State, box: *Box) Signal {
    const is_focus_hot = box.has(flag.focus_hot) and !box.has(flag.focus_hot_disabled);
    var sig: Signal = .{ .box = box, .event_flags = self.input.modifiers };
    const rect = box.clippedRect();

    // an open menu covers what is under it, and its submenu the menu too
    var in_submenu = false;
    var in_menu = false;
    var p: ?*Box = box;
    while (p) |b| : (p = b.parent) {
        in_submenu = in_submenu or b == self.submenu.root;
        in_menu = in_menu or b == self.ctx_menu_root or b == self.submenu.root;
    }
    const covers: [2]?base.Bounds = .{
        if (!in_menu and self.ctx_menu_open) (if (self.ctx_menu_root) |m| m.rect else null) else null,
        if (!in_submenu and self.ctx_menu_open and !self.submenu.key.isZero()) (if (self.submenu.root) |m| m.rect else null) else null,
    };

    var view_scrolled = false;
    var it: ?*event.EventNode = null;
    while (self.nextEvent(it)) |node| {
        it = node;
        if (takeEvent(self, box, &sig, node.v, rect, &covers, is_focus_hot, &view_scrolled)) self.eatEvent(node);
    }

    if (view_scrolled) anim.clampView(box);

    // active: dragging, and double or triple dragging after such clicks
    if (box.has(flag.mouse_clickable)) for (0..MouseButton.count) |i| {
        const b: MouseButton = @fromBackingInt(@intCast(i));
        if (self.active_box_key[i].eql(box.key) or sig.f & sf.of(sf.left_pressed, b) != 0) {
            sig.f |= sf.of(sf.left_dragging, b);
        }
        if (sig.f & sf.of(sf.left_dragging, b) == 0) continue;
        const keys = self.press_key_history[i];
        const times = self.press_timestamp_history_us[i];
        const poss = self.press_pos_history[i];
        if (keys[0].eql(box.key) and keys[1].eql(box.key) and
            withinDoubleClick(self, times[0] -% times[1]) and
            poss[0].sub(poss[1]).length() < 10)
        {
            sig.f |= sf.of(sf.left_double_dragging, b);
        }
        if (keys[0].eql(box.key) and keys[1].eql(box.key) and keys[2].eql(box.key) and
            withinDoubleClick(self, times[0] -% times[1]) and
            withinDoubleClick(self, times[1] -% times[2]) and
            poss[0].sub(poss[1]).length() < 10 and
            poss[1].sub(poss[2]).length() < 10)
        {
            sig.f |= sf.of(sf.left_triple_dragging, b);
        }
    };

    const mouse_in = rect.contains(self.mouse) and !covered(&covers, self.mouse);
    if (mouse_in) sig.f |= sf.mouse_over;

    // hovering, when no other box is hot or active
    if (box.has(flag.mouse_clickable) and mouse_in and
        (self.hot_box_key.isZero() or self.hot_box_key.eql(box.key)) and
        freeOrSelf(self, box, .left) and freeOrSelf(self, box, .middle) and freeOrSelf(self, box, .right))
    {
        self.hot_box_key = box.key;
        sig.f |= sf.hovering;
    }

    // a box of the active box's group takes over
    if (box.has(flag.mouse_clickable) and mouse_in and !box.group_key.isZero()) {
        for (0..MouseButton.count) |i| {
            const b: MouseButton = @fromBackingInt(@intCast(i));
            const active_group = if (self.boxFromKey(self.active_box_key[i])) |a| a.group_key else Key.zero;
            if (box.group_key.eql(active_group)) {
                self.hot_box_key = box.key;
                self.active_box_key[i] = box.key;
                sig.f |= sf.hovering | sf.of(sf.dragging, b);
            }
        }
    }

    if (box.has(flag.drop_site)) {
        if (mouse_in and (self.drop_hot_box_key.isZero() or self.drop_hot_box_key.eql(box.key))) {
            self.drop_hot_box_key = box.key;
        } else if (!mouse_in and self.drop_hot_box_key.eql(box.key)) {
            self.drop_hot_box_key = .zero;
        }
    }

    // a click outside the menu closes it
    if (!in_menu and sig.f & (sf.left_pressed | sf.right_pressed | sf.middle_pressed) != 0) {
        self.ctxMenuClose();
    }

    // a click in a navigating parent moves its focus here
    if (focus.navParent(self)) |nav| {
        if (box.has(flag.click_to_focus) and sig.f & sf.pressed != 0) {
            nav.default_nav_focus_next_hot_key = box.key;
            if (!nav.default_nav_focus_active_key.eql(box.key)) nav.default_nav_focus_next_active_key = .zero;
        }
    }
    return sig;
}

/// Within the system's double-click time, in microseconds.
fn withinDoubleClick(self: *const State, d_us: u64) bool {
    return @as(f32, @floatFromInt(d_us)) <= 1000000 * self.input.double_click_time;
}

fn freeOrSelf(self: *const State, box: *const Box, b: MouseButton) bool {
    const k = self.active_box_key[b.index()];
    return k.isZero() or k.eql(box.key);
}

/// What one event does to `box` and its signal; true when the box takes it.
fn takeEvent(self: *State, box: *Box, sig: *Signal, evt: event.Event, rect: base.Bounds, covers: *const [2]?base.Bounds, is_focus_hot: bool, view_scrolled: *bool) bool {
    var taken = false;
    const in_bounds = !covered(covers, evt.pos) and rect.contains(evt.pos);
    const button = MouseButton.fromKey(evt.key);
    const b = button orelse .left;
    const i = b.index();
    const is_mouse = button != null;
    sig.event_flags |= evt.modifiers;

    if (box.has(flag.mouse_clickable) and evt.kind == .press and in_bounds and is_mouse) {
        self.hot_box_key = box.key;
        self.active_box_key[i] = box.key;
        sig.f |= sf.of(sf.left_pressed, b);
        self.drag_start_mouse = evt.pos;
        const keys = &self.press_key_history[i];
        const times = &self.press_timestamp_history_us[i];
        const poss = &self.press_pos_history[i];
        if (keys[0].eql(box.key) and withinDoubleClick(self, evt.timestamp_us -% times[0])) {
            sig.f |= sf.of(sf.left_double_clicked, b);
        }
        if (keys[0].eql(box.key) and keys[1].eql(box.key) and
            withinDoubleClick(self, evt.timestamp_us -% times[0]) and
            withinDoubleClick(self, times[0] -% times[1]))
        {
            sig.f |= sf.of(sf.left_triple_clicked, b);
        }
        // through copies: a literal assigned in place would read what it wrote
        const k0 = keys.*;
        const t0 = times.*;
        const p0 = poss.*;
        keys.* = .{ box.key, k0[0], k0[1] };
        times.* = .{ evt.timestamp_us, t0[0], t0[1] };
        poss.* = .{ evt.pos, p0[0], p0[1] };
        taken = true;
    }

    if (box.has(flag.mouse_clickable) and evt.kind == .release and is_mouse and self.active_box_key[i].eql(box.key)) {
        if (in_bounds) {
            sig.f |= sf.of(sf.left_released, b) | sf.of(sf.left_clicked, b);
        } else {
            self.hot_box_key = .zero;
            sig.f |= sf.of(sf.left_released, b);
        }
        self.active_box_key[i] = .zero;
        taken = true;
    }

    if (box.has(flag.keyboard_clickable) and is_focus_hot and evt.kind == .press and evt.slot == .accept) {
        sig.f |= sf.keyboard_pressed;
        taken = true;
    }

    // copying the focused box's text
    const ef = event.event_flag;
    if (is_focus_hot and evt.flags & ef.copy != 0 and evt.flags & ef.delete == 0 and !box.key.isZero()) {
        self.clipboard_copy_key = box.key;
        taken = true;
    }

    // the fastpath character typed in a focused ancestor clicks the box
    if (box.has(flag.clickable) and evt.string.len != 0) if (box.fastpath_codepoint) |cp| {
        if (ancestorIsFocused(box) and singleCodepoint(evt.string) == cp) {
            taken = true;
            sig.f |= sf.clicked | sf.pressed;
        }
    };

    const plain_or_shift = evt.modifiers == 0 or evt.modifiers == wm.modifier.shift;
    if (evt.kind == .scroll and plain_or_shift and in_bounds) {
        const d = evt.delta_2f32;
        var delta = d;
        if (evt.modifiers & wm.modifier.shift != 0) delta = .{ .x = d.y, .y = d.x };
        if (box.has(flag.scroll)) {
            sig.scroll.x +%= scrollSteps(delta.x);
            sig.scroll.y +%= scrollSteps(delta.y);
            taken = true;
        }
        if (box.has(flag.view_scroll) and box.first_touched_build_index != box.last_touched_build_index) {
            if (!box.has(flag.view_scroll_x)) {
                if (delta.y == 0) delta.y = delta.x;
                delta.x = 0;
            }
            if (!box.has(flag.view_scroll_y)) {
                if (delta.x == 0) delta.x = delta.y;
                delta.y = 0;
            }
            box.view_off_target = box.view_off_target.add(delta);
            view_scrolled.* = true;
            taken = true;
        }
    }
    return taken;
}

fn covered(covers: *const [2]?base.Bounds, pos: base.PointF32) bool {
    return base.containsOpt(covers[0], pos) or base.containsOpt(covers[1], pos);
}

fn ancestorIsFocused(box: *const Box) bool {
    var focused = false;
    var p = box.parent;
    while (p) |b| : (p = b.parent) {
        if (b.has(flag.focus_active)) {
            focused = true;
            if (b.has(flag.focus_active_disabled) or !b.default_nav_focus_active_key.isZero()) return false;
        }
    }
    return focused;
}

/// The codepoint `s` is, if it is exactly one; `s` is not empty.
fn singleCodepoint(s: []const u8) ?u21 {
    const d = fnt.decode(s);
    return if (d.size == s.len) d.codepoint else null;
}

/// A scroll delta in steps of 40, at least one.
fn scrollSteps(d: f32) i16 {
    var steps: i16 = @intFromFloat(std.math.clamp(@trunc(d / 40), -32768, 32767));
    if (d > 0 and steps == 0) steps = 1;
    if (d < 0 and steps == 0) steps = -1;
    return steps;
}
