//! Default focus navigation, at the start of a build: tab, shift+tab and
//! the arrows move the hot focus among the clickable boxes under the box
//! that navigates them, and escape backs out of the active focus.
//!
//! After the "do default navigation" part of `ui_begin_build`
//! (`src/ui/ui_core.c`), commit d33d0a49 of EpicGames/raddebugger; MIT,
//! Copyright (c) Epic Games Tools.

const std = @import("std");
const base = @import("base.zig");
const event = @import("event.zig");
const wm = @import("wm.zig");
const Box = @import("Box.zig");
const State = @import("State.zig");

const Allocator = std.mem.Allocator;
const Axis2 = base.Axis2;
const Candidates = std.ArrayList(?*Box);
const flag = Box.flag;

/// Moves the focus of the last build's navigation root by this frame's
/// navigation events; forgets the root.
pub fn defaultNavigation(self: *State, scratch: Allocator) Allocator.Error!void {
    defer self.default_nav_root_key = .zero;
    const nav_root = self.boxFromKey(self.default_nav_root_key) orelse return;

    // no child has the active focus: navigate at this level
    if (nav_root.default_nav_focus_active_key.isZero()) while (true) {
        const focus_box = self.boxFromKey(nav_root.default_nav_focus_next_hot_key);
        var candidates: Candidates = .empty;
        var nav_next = self.keyPress(0, .tab);
        var nav_prev = self.keyPress(wm.modifier.shift, .tab);
        var axis_lock: ?Axis2 = null;
        for (self.events.nodes.items) |*node| {
            if (node.eaten) continue;
            const d = node.v.delta_2s32;
            if (d.x == 0 and d.y == 0) continue;
            const nav_x = nav_root.has(flag.default_focus_nav_x);
            const nav_y = nav_root.has(flag.default_focus_nav_y);
            var taken = false;
            if (((d.x > 0 and nav_x) or d.x == 0) and ((d.y > 0 and nav_y) or d.y == 0)) {
                taken = true;
                nav_next = true;
            }
            if (((d.x < 0 and nav_x) or d.x == 0) and ((d.y < 0 and nav_y) or d.y == 0)) {
                taken = true;
                nav_prev = true;
            }
            if (node.v.flags & event.event_flag.explicit_directional != 0) {
                axis_lock = if (d.x != 0) .x else .y;
            }
            if (taken) self.events.eat(node);
        }

        const moved = nav_next or nav_prev;
        const start = focus_box orelse nav_root;
        if (nav_next) try searchForward(scratch, &candidates, nav_root, start, axis_lock);
        if (nav_prev) try searchBackward(scratch, &candidates, nav_root, start, axis_lock);

        // the nearest across the locked axis, or the first
        var next_focus = focus_box;
        var best: f32 = 1000000;
        const from = (if (focus_box) |f| f.rect else base.Bounds{}).center();
        for (candidates.items) |cand| {
            var distance: f32 = 0;
            if (axis_lock) |lock| {
                const at = (if (cand) |c| c.rect else base.Bounds{}).center();
                distance = @abs(base.get(at, lock.flip()) - base.get(from, lock.flip()));
            }
            if (distance < best and cand != focus_box) {
                next_focus = cand;
                best = distance;
            }
        }
        nav_root.default_nav_focus_next_hot_key = if (next_focus) |b| b.key else .zero;
        if (!moved) break;
    };

    // some child has the active focus: escape backs out of the deepest
    if (!nav_root.default_nav_focus_active_key.isZero()) while (self.slotPress(.cancel)) {
        var prev_root = nav_root;
        var focus_root = self.boxFromKey(nav_root.default_nav_focus_active_key);
        while (focus_root) |fr| {
            const next_root = self.boxFromKey(fr.default_nav_focus_active_key) orelse {
                prev_root.default_nav_focus_next_active_key = .zero;
                break;
            };
            prev_root = fr;
            focus_root = next_root;
        }
    };
}

fn isCandidate(box: *const Box, start: *const Box, moved: [2]u64, axis_lock: ?Axis2) bool {
    if (box == start or box.has(flag.focus_nav_skip) or !box.has(flag.clickable)) return false;
    return if (axis_lock) |lock| moved[lock.index()] > 0 else true;
}

fn doneAfter(moved: [2]u64, axis_lock: ?Axis2) bool {
    return if (axis_lock) |lock| moved[lock.index()] > 1 else true;
}

fn bump(moved: *[2]u64, parent: ?*const Box) void {
    if (parent) |p| moved[p.child_layout_axis.index()] += 1;
}

/// Depth-first, first to last, within `nav_root`; null ends the walk.
fn searchForward(scratch: Allocator, out: *Candidates, nav_root: *Box, start: *Box, axis_lock: ?Axis2) Allocator.Error!void {
    var moved: [2]u64 = .{ 0, 0 };
    var box = start;
    while (true) {
        if (isCandidate(box, start, moved, axis_lock)) {
            try out.append(scratch, box);
            if (doneAfter(moved, axis_lock)) return;
        }
        const last = box;
        if (box.first) |f| {
            bump(&moved, box);
            box = f;
        } else {
            var p: ?*Box = box;
            while (p) |pb| : (p = pb.parent) {
                if (pb == nav_root) break;
                if (pb.next) |n| {
                    bump(&moved, pb.parent);
                    box = n;
                    break;
                }
            }
        }
        if (last == box) return out.append(scratch, null);
    }
}

/// Depth-first, last to first, within `nav_root`; null ends the walk.
fn searchBackward(scratch: Allocator, out: *Candidates, nav_root: *Box, start: *Box, axis_lock: ?Axis2) Allocator.Error!void {
    var moved: [2]u64 = .{ 0, 0 };
    var box = start;
    while (true) {
        if (isCandidate(box, start, moved, axis_lock)) {
            try out.append(scratch, box);
            if (doneAfter(moved, axis_lock)) return;
        }
        const last = box;
        var root_descendant: ?*Box = null;
        if (box == nav_root and box == start) {
            var d = box.last;
            while (d) |db| : (d = db.last) {
                bump(&moved, db.parent);
                root_descendant = db;
            }
        }
        var prev_descendant: ?*Box = null;
        var d = box.prev;
        while (d) |db| : (d = db.last) {
            bump(&moved, db.parent);
            prev_descendant = db;
        }
        if (root_descendant orelse prev_descendant) |b| {
            box = b;
        } else if (box.parent != nav_root) {
            bump(&moved, box.parent);
            // past the top of the tree: the reference's nil box ends the walk
            box = box.parent orelse return out.append(scratch, null);
        }
        if (last == box) return out.append(scratch, null);
    }
}
