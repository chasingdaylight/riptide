//! The drop sites shown while a tab is dragged: at the root's two other
//! ends and at the boundaries between a parent's children, which split
//! there; at a leaf's middle and toward its sides, which move the tab into
//! it or split it; and the whole leaf, which sends the tab to its tab bar.
//! A site under the mouse shows where the new panel would go.
//!
//! After the "boundary tab-drag/drop sites", "build combined split+movetab
//! drag/drop sites" and "build catch-all panel drop-site" parts of
//! `rd_window_frame` (`src/raddbg/raddbg_core.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const core = @import("../core/__root__.zig");
const Frame = @import("Frame.zig");
const Panel = @import("Panel.zig");

const Axis2 = core.Axis2;
const Bounds = core.Bounds;
const Box = core.Box;
const Dir2 = core.Dir2;
const Key = core.Key;
const PointF32 = core.PointF32;
const Side = core.Side;
const State = core.State;
const flag = core.box_flag;

/// How a site draws what it does.
const Look = union(enum) {
    /// two bars, a boundary between them
    boundary,
    /// two bars, the one on the new panel's side filled
    split: Side,
    /// one filled box
    center,
};

/// The sites of `panel`, which has children, in `panel_rect`: for the root,
/// one at either end across its axis; and one at each boundary between its
/// children and at its two ends.
pub fn nonLeaf(frame: *Frame, ui: *State, panel: *Panel, panel_rect: Bounds) core.Error!void {
    const drag = &frame.drag;
    if (!drag.isActive() or frame.tree.tabFromId(drag.tab) == null) return;
    const fs = ui.top(.font_size);
    const major = @ceil(fs * 7);
    const minor = @ceil(fs * 5);
    try ui.pushCornerRadius(fs * 0.5);
    defer ui.popCornerRadius();

    // the root splits on one axis; these split it on the other
    if (panel == frame.tree.root) {
        const axis = panel.split_axis.flip();
        const mid = core.axisComponent(panel_rect.center(), axis.flip());
        for ([_]Side{ .min, .max }) |side| {
            var rect = panel_rect;
            span(&rect, axis.flip(), mid - major / 2, mid + major / 2);
            const edge = core.axisComponent(corner(panel_rect, side), axis);
            span(&rect, axis, edge - minor / 2, edge + minor / 2);
            const key = try Key.fromPrint(ui.buildArena(), .zero, "root_extra_split_{s}", .{@tagName(side)});
            const box = try site(ui, key, rect, axis, .boundary);
            if (!isDropHot(ui, box)) continue;
            var target = rect;
            span(&target, axis, lo(rect, axis) - major, hi(rect, axis) + major);
            span(&target, axis.flip(), lo(panel_rect, axis.flip()), hi(panel_rect, axis.flip()));
            try futureSplit(ui, target.pad(-fs * 2));
            if (drag.drop()) try frame.push(.split_panel, .{ .dst_panel = panel.id, .dir2 = dirOf(axis, side), .panel = drag.panel, .view = drag.tab });
        }
    }

    // the boundaries, the first child's start and the last one's end
    const axis = panel.split_axis;
    var child: ?*Panel = panel.first;
    while (true) {
        const child_rect = Panel.targetRectChild(panel_rect, panel, child);
        const c = child_rect.center();
        var rect: Bounds = .{ .min = c, .max = c };
        const edge = lo(child_rect, axis);
        span(&rect, axis, edge - minor / 2, edge + minor / 2);
        const mid = core.axisComponent(c, axis.flip());
        span(&rect, axis.flip(), mid - major / 2, mid + major / 2);
        const child_id = if (child) |ch| ch.id else 0;
        const key = try Key.fromPrint(ui.buildArena(), .zero, "drop_boundary_{d}_{d}", .{ panel.id, child_id });
        const box = try site(ui, key, rect, axis, .boundary);
        if (isDropHot(ui, box)) {
            var target = rect;
            span(&target, axis, lo(rect, axis) - major, hi(rect, axis) + major);
            span(&target, axis.flip(), lo(child_rect, axis.flip()), hi(child_rect, axis.flip()));
            try futureSplit(ui, target.pad(-fs * 2));
            // past the last child, the last one splits toward its end
            const dst, const side: Side = if (child) |ch| .{ ch, .min } else .{ panel.last orelse break, .max };
            if (drag.drop()) try frame.push(.split_panel, .{ .dst_panel = dst.id, .dir2 = dirOf(axis, side), .panel = drag.panel, .view = drag.tab });
        }
        const ch = child orelse break;
        child = ch.next;
    }
}

/// The sites in the middle of the leaf `panel`, while the mouse is over it
/// and over no other site: the middle one moves the tab into it, the
/// others split it, but not along its parent's axis.
pub fn leaf(frame: *Frame, ui: *State, panel: *Panel, panel_rect: Bounds) core.Error!void {
    const drag = &frame.drag;
    if (!drag.isActive() or frame.tree.tabFromId(drag.tab) == null or
        !panel_rect.contains(ui.mouse) or !ui.dropHotKey().isZero()) return;
    const fs = ui.top(.font_size);
    var dim = @ceil(fs * 7);
    dim = @min(dim, core.axisComponent(panel_rect.size(), panel.split_axis) / 4);
    dim = @max(dim, @ceil(fs * 3));
    const half = dim / 2;
    const center = panel_rect.center();
    const Site = struct { name: []const u8, dir: ?Dir2, x: f32, y: f32 };
    const sites = [_]Site{
        .{ .name = "center", .dir = null, .x = 0, .y = 0 },
        .{ .name = "up", .dir = .up, .x = 0, .y = -dim },
        .{ .name = "down", .dir = .down, .x = 0, .y = dim },
        .{ .name = "left", .dir = .left, .x = -dim, .y = 0 },
        .{ .name = "right", .dir = .right, .x = dim, .y = 0 },
    };
    // the reference's root has a parent of no panel, whose axis is x
    const parent_axis: Axis2 = if (panel.parent) |p| p.split_axis else .x;
    var keys: [sites.len]Key = undefined;
    {
        try ui.pushCornerRadius(fs * 0.5);
        defer ui.popCornerRadius();
        for (sites, &keys) |s, *key| {
            key.* = try Key.fromPrint(ui.buildArena(), .zero, "drop_split_{s}_{d}", .{ s.name, panel.id });
            if (s.dir) |d| if (d.axis() == parent_axis) continue;
            const c: PointF32 = .{ .x = center.x + s.x, .y = center.y + s.y };
            const rect: Bounds = .{ .min = .{ .x = c.x - half, .y = c.y - half }, .max = .{ .x = c.x + half, .y = c.y + half } };
            const look: Look = if (s.dir) |d| .{ .split = d.side() } else .center;
            const box = try site(ui, key.*, rect, if (s.dir) |d| d.axis() else .y, look);
            if (!isDropHot(ui, box) or !drag.drop()) continue;
            if (s.dir) |d| {
                try frame.push(.split_panel, .{ .dst_panel = panel.id, .dir2 = d, .panel = drag.panel, .view = drag.tab });
            } else {
                const last = if (panel.tabs.items.len > 0) panel.tabs.items[panel.tabs.items.len - 1].id else 0;
                try frame.push(.move_view, .{ .view = drag.tab, .dst_panel = panel.id, .panel = drag.panel, .prev_tab = last });
            }
        }
    }
    for (sites, keys) |s, key| {
        if (!key.eql(ui.dropHotKey())) continue;
        var target = panel_rect;
        if (s.dir) |d| core.axisPtr(cornerPtr(&target, d.side().flip()), d.axis()).* = core.axisComponent(center, d.axis());
        try futureSplit(ui, target.pad(-fs * 2));
    }
}

/// The whole leaf `panel` as a site while a tab is dragged; returns its
/// key, which the tab bar checks.
pub fn catchAll(frame: *Frame, ui: *State, panel: *const Panel, panel_rect: Bounds) core.Error!Key {
    const key = try Key.fromPrint(ui.buildArena(), .zero, "catchall_drop_site_{d}", .{panel.id});
    if (frame.drag.isActive()) {
        _ = try ui.pushRect(panel_rect);
        defer _ = ui.popRect();
        _ = ui.signalFromBox(try ui.buildBoxFromKey(flag.drop_site, key));
    }
    return key;
}

/// A site in `rect`, opening as it appears, its bars laid along `axis`.
fn site(ui: *State, key: Key, rect: Bounds, axis: Axis2, look: Look) core.Error!*Box {
    const padding = @ceil(ui.top(.font_size) * 0.5);
    const open_t = try ui.animate(.fromString(key, "open_t"), 1, .{ .rate = ui.animation_info.menu_animation_rate });
    _ = try ui.pushRect(rect);
    _ = try ui.push(.squish, 0.1 - 0.1 * open_t);
    _ = try ui.push(.transparency, 1 - open_t);
    const box = try ui.buildBoxFromKey(flag.drop_site | flag.draw_hot_effects, key);
    _ = ui.signalFromBox(box);
    _ = ui.pop(.transparency);
    _ = ui.pop(.squish);
    _ = ui.popRect();

    _ = try ui.push(.parent, box);
    defer _ = ui.pop(.parent);
    _ = try ui.push(.pref_width, .pct(1, 0));
    defer _ = ui.pop(.pref_width);
    _ = try ui.push(.pref_height, .pct(1, 0));
    defer _ = ui.pop(.pref_height);
    _ = try ui.spacer(.px(padding, 1));
    _ = try ui.columnBegin();
    _ = try ui.spacer(.px(padding, 1));
    _ = try ui.setNext(.group_key, key);
    _ = try ui.setNext(.child_layout_axis, axis.flip());
    const viz = try ui.buildBoxFromKey(flag.draw_background | flag.draw_border | flag.draw_drop_shadow |
        flag.draw_background_blur | flag.draw_hot_effects, .zero);
    _ = try ui.spacer(.px(padding, 1));
    _ = ui.columnEnd();
    _ = try ui.spacer(.px(padding, 1));

    _ = try ui.push(.parent, viz);
    defer _ = ui.pop(.parent);
    _ = try ui.spacer(.px(padding, 1));
    _ = try ui.setNext(.child_layout_axis, axis);
    const row = try ui.buildBoxFromKey(0, .zero);
    {
        _ = try ui.push(.parent, row);
        defer _ = ui.pop(.parent);
        _ = try ui.spacer(.px(padding, 1));
        _ = try ui.pushTag(if (look == .boundary) "" else "drop_site");
        switch (look) {
            .boundary, .split => {
                const fill: ?Side = if (look == .split) look.split else null;
                _ = try ui.buildBoxFromKey(flag.draw_border | (if (fill == .min) flag.draw_background else 0), .zero);
                _ = try ui.spacer(.px(padding, 1));
                _ = try ui.buildBoxFromKey(flag.draw_border | (if (fill == .max) flag.draw_background else 0), .zero);
            },
            .center => _ = try ui.buildBoxFromKey(flag.draw_border | flag.draw_background, .zero),
        }
        _ = ui.popTag();
        _ = try ui.spacer(.px(padding, 1));
    }
    _ = try ui.spacer(.px(padding, 1));
    return box;
}

/// Where the new panel would go, growing from its middle.
fn futureSplit(ui: *State, target: Bounds) core.Error!void {
    const c = target.center();
    const rate = ui.animation_info.menu_animation_rate;
    const rect: Bounds = .{
        .min = .{
            .x = try ui.animate(.fromString(.zero, "drop_site_v0"), target.min.x, .{ .initial = c.x, .rate = rate }),
            .y = try ui.animate(.fromString(.zero, "drop_site_v1"), target.min.y, .{ .initial = c.y, .rate = rate }),
        },
        .max = .{
            .x = try ui.animate(.fromString(.zero, "drop_site_v2"), target.max.x, .{ .initial = c.x, .rate = rate }),
            .y = try ui.animate(.fromString(.zero, "drop_site_v3"), target.max.y, .{ .initial = c.y, .rate = rate }),
        },
    };
    _ = try ui.pushRect(rect);
    defer _ = ui.popRect();
    _ = try ui.pushTag("drop_site");
    defer _ = ui.popTag();
    try ui.pushCornerRadius(ui.top(.font_size) * 2);
    defer ui.popCornerRadius();
    _ = try ui.buildBoxFromKey(flag.draw_background | flag.draw_border, .zero);
}

fn isDropHot(ui: *const State, box: *const Box) bool {
    return box.key.eql(ui.dropHotKey());
}

/// The direction toward `side` along `axis`.
fn dirOf(axis: Axis2, side: Side) Dir2 {
    return switch (axis) {
        .x => if (side == .min) .left else .right,
        .y => if (side == .min) .up else .down,
    };
}

fn corner(r: Bounds, side: Side) PointF32 {
    return if (side == .min) r.min else r.max;
}

fn cornerPtr(r: *Bounds, side: Side) *PointF32 {
    return if (side == .min) &r.min else &r.max;
}

fn lo(r: Bounds, axis: Axis2) f32 {
    return core.axisComponent(r.min, axis);
}

fn hi(r: Bounds, axis: Axis2) f32 {
    return core.axisComponent(r.max, axis);
}

/// Sets `r`'s extent along `axis`.
fn span(r: *Bounds, axis: Axis2, min: f32, max: f32) void {
    core.axisPtr(&r.min, axis).* = min;
    core.axisPtr(&r.max, axis).* = max;
}
