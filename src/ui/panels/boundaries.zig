//! The parts of the frame for panels with children: the boundaries between
//! neighbors, dragged to share their room differently, and the drop sites
//! there while a tab is dragged.
//!
//! After the "panel non-leaf UI" part of `rd_window_frame`
//! (`src/raddbg/raddbg_core.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const core = @import("../core/__root__.zig");
const drop_sites = @import("drop_sites.zig");
const Frame = @import("Frame.zig");
const Panel = @import("Panel.zig");

const Bounds = core.Bounds;
const State = core.State;
const flag = core.box_flag;

/// The fewest pixels a boundary leaves either side.
const min_px = 50;

/// Builds the boundaries in `content`, each parent's after its drop sites;
/// returns whether one is being dragged (`is_changing_panel_boundaries`).
pub fn build(frame: *Frame, ui: *State, content: Bounds) core.Error!bool {
    var changing = false;
    // within the zoomed panel, which fills the content, when one is
    const root = frame.tree.navRoot();
    var it: ?*Panel = root;
    while (it) |panel| : (it = panel.nextPre(root)) {
        if (panel.isLeaf()) continue;
        const panel_rect = if (panel == frame.tree.zoom_root) content else Panel.targetRect(content, root, panel);
        try drop_sites.nonLeaf(frame, ui, panel, panel_rect);
        var child = panel.first;
        while (child) |min_child| : (child = min_child.next) {
            const max_child = min_child.next orelse break;
            if (try boundary(ui, panel, panel_rect, min_child, max_child)) changing = true;
        }
    }
    return changing;
}

/// The boundary between `min_child` and the next, `max_child`; a double
/// click shares their room evenly. Returns whether it is being dragged.
fn boundary(ui: *State, panel: *const Panel, panel_rect: Bounds, min_child: *Panel, max_child: *Panel) core.Error!bool {
    const axis = panel.split_axis;
    const third = ui.top(.font_size) / 3;
    const min_rect = Panel.targetRectChild(panel_rect, panel, min_child);
    const max_rect = Panel.targetRectChild(panel_rect, panel, max_child);
    var rect: Bounds = .{};
    core.axisPtr(&rect.min, axis).* = core.axisComponent(min_rect.max, axis) - third;
    core.axisPtr(&rect.max, axis).* = core.axisComponent(max_rect.min, axis) + third;
    core.axisPtr(&rect.min, axis.flip()).* = core.axisComponent(panel_rect.min, axis.flip());
    core.axisPtr(&rect.max, axis.flip()).* = core.axisComponent(panel_rect.max, axis.flip());

    _ = try ui.pushRect(rect);
    defer _ = ui.popRect();
    _ = try ui.setNext(.hover_cursor, if (axis == .x) .left_right else .up_down);
    const box = try ui.buildBoxFromPrint(flag.clickable, "###{d}_{d}", .{ min_child.id, max_child.id });
    const sig = ui.signalFromBox(box);
    if (sig.doubleClicked()) {
        ui.killAction();
        const sum = min_child.pct_of_parent + max_child.pct_of_parent;
        min_child.pct_of_parent = 0.5 * sum;
        max_child.pct_of_parent = 0.5 * sum;
    } else if (sig.pressed()) {
        const v: [2]f32 = .{ min_child.pct_of_parent, max_child.pct_of_parent };
        try ui.storeDragData(std.mem.asBytes(&v));
    } else if (sig.dragging()) {
        const v = std.mem.bytesToValue([2]f32, try ui.dragData(@sizeOf([2]f32)));
        const total = core.axisComponent(panel_rect.size(), axis);
        const min_before = v[0];
        var min_after = @max(min_before * total + core.axisComponent(ui.dragDelta(), axis), min_px) / total;
        var delta = min_after - min_before;
        const max_before = v[1];
        var max_after = max_before - delta;
        if (max_after * total < min_px) {
            max_after = min_px / total;
            delta = -(max_after - max_before);
            min_after = min_before + delta;
        }
        min_child.pct_of_parent = min_after;
        max_child.pct_of_parent = max_after;
        return true;
    }
    return false;
}
