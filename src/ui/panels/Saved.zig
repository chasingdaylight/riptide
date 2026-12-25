//! A panel tree as plain data, for the interface's next code to make it
//! from again (#787): as `config.zig`'s text has it, and with the IDs of
//! the panels and tabs, which what a program keeps refers to them by.
//! Every field has a default, for a form written before the field was there.

const std = @import("std");
const core = @import("../core/__root__.zig");
const PanelNode = @import("Panel.zig");
const Tree = @import("Tree.zig");

const Allocator = std.mem.Allocator;
const Id = PanelNode.Id;

const Saved = @This();

pub const Setting = struct { name: []const u8 = "", value: []const u8 = "" };

pub const Tab = struct {
    id: Id = 0,
    view: []const u8 = "",
    expr: []const u8 = "",
    settings: []const Setting = &.{},
};

pub const Panel = struct {
    id: Id = 0,
    /// Its parent's place in `panels`, which is before its own.
    parent: usize = 0,
    share: f32 = 1,
    tabs_on_bottom: bool = false,
    tabs: []const Tab = &.{},
    /// The tab selected, by ID; 0 for none.
    selected: Id = 0,
};

/// The root first, each panel before its children, first to last.
panels: []const Panel = &.{},
split: core.Axis2 = .x,
focused: Id = 0,
zoomed: Id = 0,
next_id: Id = 1,

pub const Error = Allocator.Error || error{
    /// No panel, one whose parent is not before it, or an ID used twice.
    BadSaved,
};

/// `tree` as data, its lists in `arena`; the strings are the tree's.
pub fn take(arena: Allocator, tree: *const Tree) Allocator.Error!Saved {
    var list: std.ArrayList(Panel) = .empty;
    var ids: std.ArrayList(Id) = .empty;
    var it: ?*PanelNode = tree.root;
    while (it) |p| : (it = p.nextPre(tree.root)) {
        const tabs = try arena.alloc(Tab, p.tabs.items.len);
        for (p.tabs.items, tabs) |t, *to| {
            const settings = try arena.alloc(Setting, t.settings.items.len);
            for (t.settings.items, settings) |s, *x| x.* = .{ .name = s.name, .value = s.value };
            to.* = .{ .id = t.id, .view = t.view, .expr = t.expr, .settings = settings };
        }
        try ids.append(arena, p.id);
        try list.append(arena, .{
            .id = p.id,
            .parent = if (p.parent) |par| std.mem.findScalar(Id, ids.items, par.id) orelse 0 else 0,
            .share = p.pct_of_parent,
            .tabs_on_bottom = p.tab_side == .max,
            .tabs = tabs,
            .selected = if (p.selected_tab) |t| t.id else 0,
        });
    }
    return .{
        .panels = list.items,
        .split = tree.root.split_axis,
        .focused = tree.focused.id,
        .zoomed = if (tree.zoom_root) |z| z.id else 0,
        .next_id = tree.next_id,
    };
}

/// The tree `self` stands for.
pub fn make(self: *const Saved, gpa: Allocator) Error!Tree {
    if (self.panels.len == 0) return error.BadSaved;
    var tree: Tree = try .init(gpa, self.split);
    errdefer tree.deinit();
    const nodes = try gpa.alloc(*PanelNode, self.panels.len);
    defer gpa.free(nodes);
    for (self.panels, nodes, 0..) |*from, *to, i| {
        if (i > 0 and from.parent >= i) return error.BadSaved;
        const p = if (i == 0) tree.root else made: {
            const p = try tree.newPanel(from.share);
            const parent = nodes[from.parent];
            parent.insertChild(parent.last, p);
            break :made p;
        };
        to.* = p;
        p.pct_of_parent = from.share;
        p.tab_side = if (from.tabs_on_bottom) .max else .min;
        for (from.tabs) |*t| {
            const last = if (p.tabs.items.len > 0) p.tabs.items[p.tabs.items.len - 1] else null;
            const tab = try tree.newTab(p, last, t.view);
            if (t.expr.len != 0) try tree.setTabExpr(tab, t.expr);
            for (t.settings) |s| try tree.setTabSetting(tab, s.name, s.value);
            if (t.id == from.selected) p.selected_tab = tab;
        }
    }
    try self.giveIds(gpa, &tree, nodes);
    tree.fixAxes();
    tree.focused = tree.panelFromId(self.focused) orelse tree.root.firstLeaf();
    tree.zoom_root = if (self.zoomed != 0) tree.panelFromId(self.zoomed) else null;
    return tree;
}

/// Gives the panels `nodes` of `tree` and their tabs their IDs, each once.
fn giveIds(self: *const Saved, gpa: Allocator, tree: *Tree, nodes: []const *PanelNode) Error!void {
    var used: std.AutoHashMapUnmanaged(Id, void) = .empty;
    defer used.deinit(gpa);
    var last: Id = 0;
    for (self.panels, nodes) |*from, p| {
        p.id = from.id;
        if (p.id == 0 or (try used.getOrPut(gpa, p.id)).found_existing) return error.BadSaved;
        last = @max(last, p.id);
        for (from.tabs, p.tabs.items) |*t, tab| {
            tab.id = t.id;
            if (t.id == 0 or (try used.getOrPut(gpa, t.id)).found_existing) return error.BadSaved;
            last = @max(last, t.id);
        }
    }
    if (last == std.math.maxInt(Id)) return error.BadSaved;
    tree.next_id = @max(self.next_id, last + 1);
}
