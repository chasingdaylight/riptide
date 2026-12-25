//! A panel of a window's panel tree: a split of its parent along the
//! parent's axis, by a share of it, and either children of its own or,
//! as a leaf, tabs with one selected.
//!
//! After `CFG_PanelNode`, `CFG_PanelNodeRec`,
//! `cfg_panel_node_rec__depth_first`,
//! `cfg_target_rect_from_panel_node_child` and
//! `cfg_target_rect_from_panel_node` (`src/config/config_panels.h`,
//! `config_panels.c`), commit d33d0a49 of EpicGames/raddebugger; MIT,
//! Copyright (c) Epic Games Tools. The reference rebuilds its panels from
//! the configuration tree each frame; here the panels are kept, and the
//! nil panel is `null`.

const std = @import("std");
const core = @import("../core/__root__.zig");

const Allocator = std.mem.Allocator;
const Axis2 = core.Axis2;
const Bounds = core.Bounds;
const Side = core.Side;

const Panel = @This();

/// Names a panel or a tab while it lives; never reused in a tree.
pub const Id = u64;

/// A tab: which view it shows, by the view's name.
pub const Tab = struct {
    id: Id,
    panel: *Panel,
    /// Owned by the tree.
    view: []const u8,
    /// What the view shows (the reference's `expression`), such as a
    /// file's path; owned by the tree, empty for none.
    expr: []const u8 = "",
    /// The tab's settings, kept with it in the layout (the reference's
    /// tab configuration: `font_size`, a text tab's `show_line_numbers`);
    /// owned by the tree.
    settings: std.ArrayList(Setting) = .empty,

    pub const Setting = struct { name: []const u8, value: []const u8 };

    /// The value of the setting `name`, if the tab has it.
    pub fn setting(self: *const Tab, name: []const u8) ?[]const u8 {
        for (self.settings.items) |s| if (std.mem.eql(u8, s.name, name)) return s.value;
        return null;
    }
};

id: Id,
first: ?*Panel = null,
last: ?*Panel = null,
next: ?*Panel = null,
prev: ?*Panel = null,
parent: ?*Panel = null,
child_count: u64 = 0,
/// How the children are laid out: the root's is the tree's, and each
/// level below takes the other axis.
split_axis: Axis2 = .x,
/// The share of the parent along the parent's axis.
pct_of_parent: f32 = 1,
tab_side: Side = .min,
tabs: std.ArrayList(*Tab) = .empty,
selected_tab: ?*Tab = null,
/// The selected or pulsing tab the tab bar last saw, the bar's width then, and
/// whether the bar still scrolls to bring it into view (`tab_bar.zig`).
bar_tab: Id = 0,
bar_width: f32 = 0,
bar_follow: bool = false,

pub fn isLeaf(self: *const Panel) bool {
    return self.first == null;
}

/// The next panel, children before siblings, first to last
/// (`cfg_panel_node_rec__depth_first_pre`); the walk does not leave `root`.
pub fn nextPre(self: *Panel, root: *const Panel) ?*Panel {
    if (self.first) |c| return c;
    var p: ?*Panel = self;
    while (p) |n| : (p = n.parent) {
        if (n == root) return null;
        if (n.next) |s| return s;
    }
    return null;
}

/// As `nextPre`, last to first (`cfg_panel_node_rec__depth_first_pre_rev`).
pub fn nextPreRev(self: *Panel, root: *const Panel) ?*Panel {
    if (self.last) |c| return c;
    var p: ?*Panel = self;
    while (p) |n| : (p = n.parent) {
        if (n == root) return null;
        if (n.prev) |s| return s;
    }
    return null;
}

/// The first leaf down the first children (the focus after a close).
pub fn firstLeaf(self: *Panel) *Panel {
    var p = self;
    while (p.first) |c| p = c;
    return p;
}

/// Whether `self` is `ancestor` or below it.
pub fn isWithin(self: *const Panel, ancestor: *const Panel) bool {
    var p: ?*const Panel = self;
    while (p) |n| : (p = n.parent) if (n == ancestor) return true;
    return false;
}

/// Links `child` after `prev`, or first without one
/// (`cfg_node_insert_child`).
pub fn insertChild(self: *Panel, prev: ?*Panel, child: *Panel) void {
    child.parent = self;
    child.prev = prev;
    child.next = if (prev) |p| p.next else self.first;
    if (child.prev) |p| p.next = child else self.first = child;
    if (child.next) |n| n.prev = child else self.last = child;
    self.child_count += 1;
}

/// Unlinks `child`, a child of `self` (`cfg_node_unhook`).
pub fn unhook(self: *Panel, child: *Panel) void {
    if (child.prev) |p| p.next = child.next else self.first = child.next;
    if (child.next) |n| n.prev = child.prev else self.last = child.prev;
    child.parent = null;
    child.next = null;
    child.prev = null;
    self.child_count -= 1;
}

/// The tab's place in the tabs, if it is one of them.
pub fn tabIndex(self: *const Panel, tab: *const Tab) ?usize {
    for (self.tabs.items, 0..) |t, i| if (t == tab) return i;
    return null;
}

/// Adds `tab` after `prev` (at the end if `prev` is not here), or first
/// without one.
pub fn insertTab(self: *Panel, gpa: Allocator, prev: ?*Tab, tab: *Tab) Allocator.Error!void {
    try self.tabs.ensureUnusedCapacity(gpa, 1);
    self.insertTabAssumeCapacity(prev, tab);
}

pub fn insertTabAssumeCapacity(self: *Panel, prev: ?*Tab, tab: *Tab) void {
    const at = if (prev) |p| (if (self.tabIndex(p)) |i| i + 1 else self.tabs.items.len) else 0;
    self.tabs.insertAssumeCapacity(at, tab);
    tab.panel = self;
}

/// Takes `tab` out of the tabs; it is no longer selected.
pub fn removeTab(self: *Panel, tab: *Tab) void {
    const i = self.tabIndex(tab) orelse return;
    _ = self.tabs.orderedRemove(i);
    if (self.selected_tab == tab) self.selected_tab = null;
}

/// `panel`'s rectangle in its parent's, `parent_rect`, rounded to pixels;
/// with no panel, the empty one past the last child
/// (`cfg_target_rect_from_panel_node_child`).
pub fn targetRectChild(parent_rect: Bounds, parent: ?*const Panel, panel: ?*const Panel) Bounds {
    var rect = parent_rect;
    if (parent) |par| {
        const size = core.axisComponent(parent_rect.size(), par.split_axis);
        const lo = core.axisPtr(&rect.min, par.split_axis);
        const hi = core.axisPtr(&rect.max, par.split_axis);
        hi.* = lo.*;
        var child = par.first;
        while (child) |c| : (child = c.next) {
            hi.* += size * c.pct_of_parent;
            if (panel) |p| if (c == p) break;
            lo.* = hi.*;
        }
    }
    return .{
        .min = .{ .x = @round(rect.min.x), .y = @round(rect.min.y) },
        .max = .{ .x = @round(rect.max.x), .y = @round(rect.max.y) },
    };
}

/// `panel`'s rectangle when `root` fills `root_rect`
/// (`cfg_target_rect_from_panel_node`).
pub fn targetRect(root_rect: Bounds, root: *const Panel, panel: *const Panel) Bounds {
    if (panel == root) return targetRectChild(root_rect, root.parent, panel);
    const parent = panel.parent orelse return targetRectChild(root_rect, null, panel);
    const parent_rect = if (parent == root) root_rect else targetRect(root_rect, root, parent);
    return targetRectChild(parent_rect, parent, panel);
}
