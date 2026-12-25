//! Layout, one axis at a time: sizes that need nothing else (pixels, text),
//! sizes from an ancestor (percent of parent), sizes from the children
//! (children sum), then children shrunk to fit their parent by their
//! strictness, then positions, with floating boxes left where they are put
//! and the view offset of scrolling parents applied.
//!
//! After `ui_calc_sizes_standalone__in_place`,
//! `ui_calc_sizes_upwards_dependent__in_place`,
//! `ui_calc_sizes_downwards_dependent__in_place`,
//! `ui_layout_enforce_constraints__in_place`, `ui_layout_position__in_place`
//! and `ui_layout_root` (`src/ui/ui_core.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const base = @import("base.zig");
const size = @import("size.zig");
const Box = @import("Box.zig");
const State = @import("State.zig");

const Allocator = std.mem.Allocator;
const Axis2 = base.Axis2;
const flag = Box.flag;
const get = base.get;
const ptr = base.ptr;

fn floating(b: *const Box, axis: Axis2) bool {
    return b.has(flag.onAxis(flag.floating_x, axis));
}

fn overflows(b: *const Box, axis: Axis2) bool {
    return b.has(flag.onAxis(flag.allow_overflow_x, axis));
}

fn prefKind(b: *const Box, axis: Axis2) ?size.SizeKind {
    return if (b.pref_size[axis.index()]) |s| s.kind else null;
}

/// Pixels and text content (`ui_calc_sizes_standalone__in_place`).
pub fn calcSizesStandalone(root: *Box, axis: Axis2) void {
    var it: ?*Box = root;
    while (it) |b| : (it = b.recDfPre(root).next) {
        const s = b.pref_size[axis.index()] orelse continue;
        switch (s.kind) {
            .pixels => ptr(&b.fixed_size, axis).* = s.value,
            // the reference takes the text's width on both axes
            .text_content => ptr(&b.fixed_size, axis).* = s.value + b.display_fruns.dim.x + b.text_padding * 2,
            .parent_pct, .children_sum => {},
        }
    }
}

/// Percent of the nearest ancestor whose size is known
/// (`ui_calc_sizes_upwards_dependent__in_place`); without one, 0.
pub fn calcSizesUpwardsDependent(root: *Box, axis: Axis2) void {
    var it: ?*Box = root;
    while (it) |b| : (it = b.recDfPre(root).next) {
        const s = b.pref_size[axis.index()] orelse continue;
        if (s.kind != .parent_pct) continue;
        var fixed_parent: ?*Box = null;
        var p = b.parent;
        while (p) |pb| : (p = pb.parent) {
            const known = if (prefKind(pb, axis)) |k| k != .children_sum else false;
            if (pb.has(flag.onAxis(flag.fixed_width, axis)) or known) {
                fixed_parent = pb;
                break;
            }
        }
        const parent_size = if (fixed_parent) |fp| get(fp.fixed_size, axis) else 0;
        ptr(&b.fixed_size, axis).* = parent_size * s.value;
    }
}

/// Children sum, after the children (`ui_calc_sizes_downwards_dependent__in_place`).
pub fn calcSizesDownwardsDependent(root: *Box, axis: Axis2) void {
    var it: ?*Box = root;
    while (it) |box| {
        const rec = box.recDfPre(root);
        // the box and the ancestors the walk leaves, deepest first
        var b_it: ?*Box = box;
        var pop_idx: i32 = 0;
        while (b_it) |b| : ({
            b_it = b.parent;
            pop_idx += 1;
        }) {
            if (pop_idx > rec.pop_count) break;
            if (prefKind(b, axis) != .children_sum) continue;
            var sum: f32 = 0;
            var c = b.first;
            while (c) |child| : (c = child.next) {
                if (floating(child, axis)) continue;
                const cs = get(child.fixed_size, axis);
                sum = if (axis == b.child_layout_axis) sum + cs else @max(sum, cs);
            }
            ptr(&b.fixed_size, axis).* = sum;
        }
        it = rec.next;
    }
}

/// Children shrunk to fit, percent sizes redone in boxes that overflow,
/// minimum sizes (`ui_layout_enforce_constraints__in_place`). `scratch`
/// holds each box's shares while it is done.
pub fn enforceConstraints(scratch: Allocator, root: *Box, axis: Axis2) Allocator.Error!void {
    var it: ?*Box = root;
    while (it) |box| : (it = box.recDfPre(root).next) {
        const allowed = get(box.fixed_size, axis);

        // across the layout axis, each child on its own
        if (axis != box.child_layout_axis and !overflows(box, axis)) {
            var c = box.first;
            while (c) |child| : (c = child.next) {
                if (floating(child, axis)) continue;
                const child_size = get(child.fixed_size, axis);
                const fixup = base.clamp(0, child_size - allowed, child_size);
                if (fixup > 0) ptr(&child.fixed_size, axis).* -= fixup;
            }
        }

        // along the layout axis, the children together, by their strictness
        if (axis == box.child_layout_axis and !overflows(box, axis)) {
            var total_size: f32 = 0;
            var total_weighted: f32 = 0;
            var c = box.first;
            while (c) |child| : (c = child.next) {
                if (floating(child, axis)) continue;
                total_size += get(child.fixed_size, axis);
                total_weighted += get(child.fixed_size, axis) * (1 - strictness(child, axis));
            }
            const violation = total_size - allowed;
            if (violation > 0 and total_weighted > 0) {
                const fixups = try scratch.alloc(f32, @intCast(box.child_count));
                defer scratch.free(fixups);
                @memset(fixups, 0);
                var i: usize = 0;
                c = box.first;
                while (c) |child| : ({
                    c = child.next;
                    i += 1;
                }) {
                    if (floating(child, axis)) continue;
                    fixups[i] = @max(0, get(child.fixed_size, axis) * (1 - strictness(child, axis)));
                }
                const pct = base.clamp(0, violation / total_weighted, 1);
                i = 0;
                c = box.first;
                while (c) |child| : ({
                    c = child.next;
                    i += 1;
                }) {
                    if (floating(child, axis)) continue;
                    ptr(&child.fixed_size, axis).* -= fixups[i] * pct;
                }
            }
        }

        // a box that overflows gives percent children its own size
        if (overflows(box, axis)) {
            var c = box.first;
            while (c) |child| : (c = child.next) {
                const s = child.pref_size[axis.index()] orelse continue;
                if (s.kind == .parent_pct) ptr(&child.fixed_size, axis).* = allowed * s.value;
            }
        }

        var c = box.first;
        while (c) |child| : (c = child.next) {
            const v = ptr(&child.fixed_size, axis);
            v.* = @max(v.*, get(child.min_size, axis));
        }
    }
}

fn strictness(b: *const Box, axis: Axis2) f32 {
    return if (b.pref_size[axis.index()]) |s| s.strictness else 0;
}

/// Each child after the one before on the layout axis, at the parent's
/// start across it; floating children where they were put; whole pixels
/// (`ui_layout_position__in_place`).
pub fn layoutPosition(root: *Box, axis: Axis2) void {
    var it: ?*Box = root;
    while (it) |box| : (it = box.recDfPre(root).next) {
        var layout_position: f32 = 0;
        var bounds: f32 = 0;
        var c = box.first;
        while (c) |child| : (c = child.next) {
            const original = @min(get(child.rect.min, axis), get(child.rect.max, axis));
            if (!floating(child, axis)) {
                ptr(&child.fixed_position, axis).* = layout_position;
                const cs = get(child.fixed_size, axis);
                if (box.child_layout_axis == axis) {
                    layout_position += cs;
                    bounds += cs;
                } else {
                    bounds = @max(bounds, cs);
                }
            }
            const view_off: f32 = if (child.has(flag.onAxis(flag.skip_view_off_x, axis))) 0 else @floor(get(box.view_off, axis));
            if (child.has(flag.onAxis(flag.animate_pos_x, axis))) {
                if (child.first_touched_build_index == child.last_touched_build_index) {
                    child.fixed_position_animated = child.fixed_position;
                }
                ptr(&child.rect.min, axis).* = get(box.rect.min, axis) + get(child.fixed_position_animated, axis) - view_off;
            } else {
                ptr(&child.rect.min, axis).* = get(box.rect.min, axis) + get(child.fixed_position, axis) - view_off;
            }
            ptr(&child.rect.max, axis).* = get(child.rect.min, axis) + get(child.fixed_size, axis);
            child.rect.min = .{ .x = @floor(child.rect.min.x), .y = @floor(child.rect.min.y) };
            child.rect.max = .{ .x = @floor(child.rect.max.x), .y = @floor(child.rect.max.y) };
            const new = @min(get(child.rect.min, axis), get(child.rect.max, axis));
            ptr(&child.position_delta, axis).* = new - original;
        }
        ptr(&box.view_bounds, axis).* = bounds;
    }
}

/// Every pass on `root`'s tree (`ui_layout_root`).
pub fn layoutRoot(self: *State, root: *Box, axis: Axis2) Allocator.Error!void {
    calcSizesStandalone(root, axis);
    calcSizesUpwardsDependent(root, axis);
    calcSizesDownwardsDependent(root, axis);
    try enforceConstraints(self.gpa, root, axis);
    layoutPosition(root, axis);
}
