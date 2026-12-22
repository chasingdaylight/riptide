//! The commands that change a panel tree's shape: splitting a panel,
//! closing one, and moving a tab, which closes the panel it leaves empty.
//!
//! After the `SplitPanel` (with `NewPanelLeft` and the rest), `ClosePanel`
//! and `MoveView` commands of `rd_frame` (`src/raddbg/raddbg_core.c`),
//! commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games
//! Tools. The reference queues the commands one command asks for; here
//! they run at once, in the same order. The panels' animation on a split
//! is the frame's.

const std = @import("std");
const core = @import("../core/__root__.zig");
const Panel = @import("Panel.zig");
const Tree = @import("Tree.zig");

const Allocator = std.mem.Allocator;
const Dir2 = core.Dir2;
const Tab = Panel.Tab;

/// Splits `panel` toward `dir` and returns the new, empty panel, focused.
/// On the parent's axis, the new panel is a sibling and the siblings give
/// it a share; across it, `panel` and the new one share its place half
/// and half under a new parent.
pub fn split(tree: *Tree, panel: *Panel, dir: Dir2) Allocator.Error!*Panel {
    const axis = dir.axis();
    const side = dir.side();
    const new = if (sameAxisParent(panel, axis)) |parent| new: {
        // on the parent's axis: a new sibling, the others shrunk
        const n: f32 = @floatFromInt(parent.child_count);
        const new = try tree.newPanel(1 / (n + 1));
        var child = parent.first;
        while (child) |c| : (child = c.next) c.pct_of_parent *= n / (n + 1);
        parent.insertChild(if (side == .max) panel else panel.prev, new);
        break :new new;
    } else new: {
        // across it: a new parent in its place, with it and a new sibling
        const new_parent = try tree.newPanel(panel.pct_of_parent);
        errdefer tree.destroyPanel(new_parent);
        const new = try tree.newPanel(0.5);
        panel.pct_of_parent = 0.5;
        if (panel.parent) |par| {
            const prev = panel.prev;
            par.unhook(panel);
            par.insertChild(prev, new_parent);
        } else {
            new_parent.pct_of_parent = 1;
            new_parent.split_axis = axis;
            tree.root = new_parent;
        }
        // a zoomed panel's zoom goes to the parent that takes its place
        if (tree.zoom_root == panel) tree.zoom_root = new_parent;
        const min, const max = if (side == .min) .{ new, panel } else .{ panel, new };
        new_parent.insertChild(null, min);
        new_parent.insertChild(min, max);
        break :new new;
    };
    tree.fixAxes();
    tree.focusPanel(new);
    if (panel.tab_side == .max and axis == .x) tree.setTabSide(new, .max);
    return new;
}

fn sameAxisParent(panel: *Panel, axis: core.Axis2) ?*Panel {
    const parent = panel.parent orelse return null;
    return if (parent.split_axis == axis) parent else null;
}

/// Splits `dst` toward `dir` and moves `tab` from `origin` into the new
/// panel, closing `origin` if it is left empty and is not `dst`: a tab
/// dropped on a split's drop site. Should the tab find no room, the new
/// panel stays empty.
pub fn splitWithTab(tree: *Tree, dst: *Panel, dir: Dir2, origin: *Panel, tab: *Tab) Allocator.Error!void {
    const new = try split(tree, dst, dir);
    try new.tabs.ensureUnusedCapacity(tree.gpa, 1);
    origin.removeTab(tab);
    new.insertTabAssumeCapacity(null, tab);
    if (origin.selected_tab == null and origin.tabs.items.len > 0) tree.focusTab(origin, origin.tabs.items[0]);
    if (origin != dst and origin.tabs.items.len == 0) closePanel(tree, origin);
    tree.focusTab(new, tab);
    tree.focusPanel(new);
}

/// Closes `panel` and its tabs; its siblings take its share. A parent
/// left with one child is replaced by that child, whose own children join
/// the grandparent when they lie along its axis. The root stays. A focus
/// that went with the panels closed moves to the first leaf of the kept
/// child, or of the sibling before (or else after) the panel. A zoom that
/// went with them is gone.
pub fn closePanel(tree: *Tree, panel: *Panel) void {
    const parent = panel.parent orelse return;
    var new_focus: *Panel = undefined;
    if (parent.child_count == 2) {
        // the last but one child: the other takes the parent's place
        const keep = (if (panel == parent.first) parent.last else parent.first) orelse return;
        const grandparent = parent.parent;
        const parent_prev = parent.prev;
        const pct = parent.pct_of_parent;
        new_focus = keep.firstLeaf();
        parent.unhook(keep);
        if (grandparent) |g| g.unhook(parent);
        tree.destroyPanel(parent);
        if (grandparent) |g| {
            g.insertChild(parent_prev, keep);
            keep.pct_of_parent = pct;
            // its children lie along the grandparent's axis: they join it
            if (g.split_axis == keep.split_axis and !keep.isLeaf()) {
                g.unhook(keep);
                var prev = parent_prev;
                var child = keep.first;
                while (child) |c| {
                    child = c.next;
                    keep.unhook(c);
                    g.insertChild(prev, c);
                    prev = c;
                    c.pct_of_parent *= pct;
                }
                tree.destroyPanel(keep);
            }
        } else {
            keep.pct_of_parent = 1;
            tree.root = keep;
        }
        tree.fixAxes();
    } else {
        // otherwise the panel goes and its siblings grow
        const next = panel.prev orelse panel.next orelse return;
        new_focus = next.firstLeaf();
        const removed = panel.pct_of_parent;
        parent.unhook(panel);
        tree.destroyPanel(panel);
        var child = parent.first;
        while (child) |c| : (child = c.next) c.pct_of_parent /= 1 - removed;
    }
    // only compares addresses: nothing was allocated since the frees
    if (!tree.contains(tree.focused)) tree.focusPanel(new_focus);
    if (tree.zoom_root) |z| if (!tree.contains(z)) {
        tree.zoom_root = null;
    };
}

/// Moves `tab` into `dst` after `prev`, or first without one, selects it
/// there and focuses `dst`; the panel it left selects its first tab, or
/// is closed if it has none (`MoveView`).
pub fn moveTab(tree: *Tree, tab: *Tab, dst: *Panel, prev: ?*Tab) Allocator.Error!void {
    if (prev == tab) return;
    const src = tab.panel;
    try dst.tabs.ensureUnusedCapacity(tree.gpa, 1);
    src.removeTab(tab);
    dst.insertTabAssumeCapacity(prev, tab);
    tree.focusTab(dst, tab);
    tree.focusPanel(dst);
    if (src != dst) {
        if (src.tabs.items.len > 0) {
            tree.focusTab(src, src.tabs.items[0]);
        } else {
            closePanel(tree, src);
        }
    }
}
