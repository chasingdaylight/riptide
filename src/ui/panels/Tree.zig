//! A window's panel tree: the panels, the one focused, and the commands
//! that select, move, open and close tabs and focus panels. Splitting and
//! closing panels and moving tabs between them are in `edit.zig`.
//!
//! After `CFG_PanelTree` and the panel and tab commands of `rd_frame`
//! (`FocusPanel`, its directions, `NextPanel`, `PrevPanel`, `FocusTab`, `NextTab`,
//! `PrevTab`, `MoveTabRight`, `MoveTabLeft`, `BuildTab`, `CloseTab`,
//! `TabBarTop`, `TabBarBottom`; `src/config/config_panels.h`,
//! `src/raddbg/raddbg_core.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools. Tabs the reference hides as another
//! project's are not here: every tab is shown.

const std = @import("std");
const core = @import("../core/__root__.zig");
const edit = @import("edit.zig");
const Panel = @import("Panel.zig");

const Allocator = std.mem.Allocator;
const Axis2 = core.Axis2;
const Bounds = core.Bounds;
const Dir2 = core.Dir2;
const Id = Panel.Id;
const PointF32 = core.PointF32;
const Side = core.Side;
const Tab = Panel.Tab;

const Tree = @This();

gpa: Allocator,
root: *Panel,
/// A leaf, unless a parent was focused on purpose.
focused: *Panel,
/// The panel shown in the whole window in place of the tree, if one is.
zoom_root: ?*Panel = null,
next_id: Id = 1,

/// A tree of one empty panel whose children, when it has some, are laid
/// out along `axis`.
pub fn init(gpa: Allocator, axis: Axis2) Allocator.Error!Tree {
    var self: Tree = .{ .gpa = gpa, .root = undefined, .focused = undefined };
    self.root = try self.newPanel(1);
    self.root.split_axis = axis;
    self.focused = self.root;
    return self;
}

pub fn deinit(self: *Tree) void {
    self.destroyPanel(self.root);
    self.* = undefined;
}

pub const split = edit.split;
pub const splitWithTab = edit.splitWithTab;
pub const closePanel = edit.closePanel;
pub const moveTab = edit.moveTab;

/// A panel with no links, no tabs and a share of `pct`.
pub fn newPanel(self: *Tree, pct: f32) Allocator.Error!*Panel {
    const p = try self.gpa.create(Panel);
    p.* = .{ .id = self.takeId(), .pct_of_parent = pct };
    return p;
}

/// Frees `panel`, its children and their tabs; unhook it first.
pub fn destroyPanel(self: *Tree, panel: *Panel) void {
    var child = panel.first;
    while (child) |c| {
        child = c.next;
        self.destroyPanel(c);
    }
    for (panel.tabs.items) |t| self.destroyTab(t);
    panel.tabs.deinit(self.gpa);
    self.gpa.destroy(panel);
}

/// A tab of `view` in `panel` after `prev`, or first without one.
pub fn newTab(self: *Tree, panel: *Panel, prev: ?*Tab, view: []const u8) Allocator.Error!*Tab {
    const t = try self.gpa.create(Tab);
    errdefer self.gpa.destroy(t);
    t.* = .{ .id = self.takeId(), .panel = panel, .view = try self.gpa.dupe(u8, view) };
    errdefer self.gpa.free(t.view);
    try panel.insertTab(self.gpa, prev, t);
    return t;
}

/// Sets what `tab`'s view shows.
pub fn setTabExpr(self: *Tree, tab: *Tab, expr: []const u8) Allocator.Error!void {
    const copy = try self.gpa.dupe(u8, expr);
    if (tab.expr.len != 0) self.gpa.free(tab.expr);
    tab.expr = copy;
}

/// Sets the view `tab` shows its expression in.
pub fn setTabView(self: *Tree, tab: *Tab, view: []const u8) Allocator.Error!void {
    const copy = try self.gpa.dupe(u8, view);
    self.gpa.free(tab.view);
    tab.view = copy;
}

/// Sets `tab`'s setting `name` to `value`; an empty value takes it out.
pub fn setTabSetting(self: *Tree, tab: *Tab, name: []const u8, value: []const u8) Allocator.Error!void {
    for (tab.settings.items, 0..) |*s, i| if (std.mem.eql(u8, s.name, name)) {
        if (value.len == 0) {
            self.gpa.free(s.name);
            self.gpa.free(s.value);
            _ = tab.settings.orderedRemove(i);
            return;
        }
        const copy = try self.gpa.dupe(u8, value);
        self.gpa.free(s.value);
        s.value = copy;
        return;
    };
    if (value.len == 0) return;
    try tab.settings.ensureUnusedCapacity(self.gpa, 1);
    const n = try self.gpa.dupe(u8, name);
    errdefer self.gpa.free(n);
    tab.settings.appendAssumeCapacity(.{ .name = n, .value = try self.gpa.dupe(u8, value) });
}

fn destroyTab(self: *Tree, tab: *Tab) void {
    for (tab.settings.items) |s| {
        self.gpa.free(s.name);
        self.gpa.free(s.value);
    }
    tab.settings.deinit(self.gpa);
    if (tab.expr.len != 0) self.gpa.free(tab.expr);
    self.gpa.free(tab.view);
    self.gpa.destroy(tab);
}

fn takeId(self: *Tree) Id {
    defer self.next_id += 1;
    return self.next_id;
}

/// Gives every panel below the root the other axis from its parent's, as
/// the reference does when it reads the tree.
pub fn fixAxes(self: *Tree) void {
    var it: ?*Panel = self.root;
    while (it) |p| : (it = p.nextPre(self.root)) {
        if (p.parent) |par| p.split_axis = par.split_axis.flip();
    }
}

/// `cfg_panel_node_from_tree_cfg`, by the panel's ID.
pub fn panelFromId(self: *const Tree, id: Id) ?*Panel {
    var it: ?*Panel = self.root;
    while (it) |p| : (it = p.nextPre(self.root)) if (p.id == id) return p;
    return null;
}

pub fn tabFromId(self: *const Tree, id: Id) ?*Tab {
    var it: ?*Panel = self.root;
    while (it) |p| : (it = p.nextPre(self.root)) {
        for (p.tabs.items) |t| if (t.id == id) return t;
    }
    return null;
}

/// Whether `panel` is in the tree; compares addresses only.
pub fn contains(self: *const Tree, panel: *const Panel) bool {
    var it: ?*Panel = self.root;
    while (it) |p| : (it = p.nextPre(self.root)) if (p == panel) return true;
    return false;
}

/// The zoomed panel, or else the root: where moving the focus stays.
pub fn navRoot(self: *const Tree) *Panel {
    return self.zoom_root orelse self.root;
}

/// `FocusPanel`
pub fn focusPanel(self: *Tree, panel: *Panel) void {
    self.focused = panel;
}

/// Selects `tab` in `panel`, or no tab (`FocusTab`).
pub fn focusTab(self: *Tree, panel: *Panel, tab: ?*Tab) void {
    _ = self;
    panel.selected_tab = tab;
}

/// The focused panel's tab after the selected one, around to the first
/// (`NextTab`), or before it (`PrevTab`).
pub fn cycleTab(self: *Tree, dir: enum { next, prev }) void {
    const p = self.focused;
    const tabs = p.tabs.items;
    if (tabs.len < 2) return;
    const sel = p.selected_tab orelse return;
    const i = p.tabIndex(sel) orelse return;
    const j = switch (dir) {
        .next => (i + 1) % tabs.len,
        .prev => (i + tabs.len - 1) % tabs.len,
    };
    self.focusTab(p, tabs[j]);
}

/// The leaf after the focused one, children before siblings, around to
/// the first (`NextPanel`), or before it (`PrevPanel`), within the zoomed
/// panel when one is.
pub fn cyclePanel(self: *Tree, dir: enum { next, prev }) void {
    const step = switch (dir) {
        .next => &Panel.nextPre,
        .prev => &Panel.nextPreRev,
    };
    const nav = self.navRoot();
    const from = self.focused;
    var it: ?*Panel = from;
    while (it) |p| : (it = step(p, nav)) {
        if (p != from and p.isLeaf()) return self.focusPanel(p);
    }
    it = nav;
    while (it) |p| : (it = step(p, nav)) {
        if (p != from and p.isLeaf()) return self.focusPanel(p);
    }
}

/// The leaf other than the focused panel that holds the point just past
/// the focused panel's middle edge toward `dir`, the tree laid out in a
/// square of 1000; none at the window's edge (the directional case of
/// `rd_frame`: `FocusPanelRight`, `FocusPanelLeft`, `FocusPanelUp`,
/// `FocusPanelDown`). Only leaves are taken, so the reference's second
/// walk, for the first leaf within the one found, has nothing to do.
pub fn panelToward(self: *const Tree, dir: Dir2) ?*Panel {
    const area: Bounds = .{ .max = .{ .x = 1000, .y = 1000 } };
    const src = self.focused;
    const nav = self.navRoot();
    const src_rect = Panel.targetRect(area, nav, src);
    const step: PointF32 = switch (dir) {
        .left => .{ .x = -1, .y = 0 },
        .up => .{ .x = 0, .y = -1 },
        .right => .{ .x = 1, .y = 0 },
        .down => .{ .x = 0, .y = 1 },
    };
    const dim = src_rect.size();
    const c = src_rect.center();
    const travel_dst: PointF32 = .{
        .x = c.x + (dim.x / 2 + 10) * step.x,
        .y = c.y + (dim.y / 2 + 10) * step.y,
    };
    var it: ?*Panel = nav;
    while (it) |p| : (it = p.nextPre(nav)) {
        if (p == src or !p.isLeaf()) continue;
        if (Panel.targetRect(area, nav, p).contains(travel_dst)) return p;
    }
    return null;
}

/// Moves `tab` a place right or left in its panel, around the ends
/// (`MoveTabRight`, `MoveTabLeft`).
pub fn shiftTab(self: *Tree, tab: *Tab, side: Side) Allocator.Error!void {
    const p = tab.panel;
    const tabs = p.tabs.items;
    const i = p.tabIndex(tab) orelse return;
    const prev2: ?*Tab = if (i >= 2) tabs[i - 2] else null;
    const prev: ?*Tab = if (i >= 1) tabs[i - 1] else null;
    const next: ?*Tab = if (i + 1 < tabs.len) tabs[i + 1] else null;
    var new_prev = switch (side) {
        .max => next,
        .min => prev2,
    };
    if (new_prev == prev) new_prev = tabs[tabs.len - 1];
    try self.moveTab(tab, p, new_prev);
}

/// A new tab of `view` at the end of `panel`, selected (`BuildTab`).
pub fn openTab(self: *Tree, panel: *Panel, view: []const u8) Allocator.Error!*Tab {
    const last: ?*Tab = if (panel.tabs.items.len > 0) panel.tabs.items[panel.tabs.items.len - 1] else null;
    const t = try self.newTab(panel, last, view);
    self.focusTab(panel, t);
    return t;
}

/// Closes `tab`; if it was selected, the one after it is, or else the last
/// before it (`CloseTab`). The panel stays, even with no tabs.
pub fn closeTab(self: *Tree, tab: *Tab) void {
    const p = tab.panel;
    if (p.selected_tab == tab) {
        var found = false;
        var next: ?*Tab = null;
        for (p.tabs.items) |t| {
            if (t == tab) {
                found = true;
            } else {
                next = t;
                if (found) break;
            }
        }
        self.focusTab(p, next);
    }
    p.removeTab(tab);
    self.destroyTab(tab);
}

/// `TabBarTop`, `TabBarBottom`
pub fn setTabSide(self: *Tree, panel: *Panel, side: Side) void {
    _ = self;
    panel.tab_side = side;
}
