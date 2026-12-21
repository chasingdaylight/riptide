//! The panel and tab commands, as values: the frame queues them while it
//! builds and runs them after, by the IDs of the panels and tabs they
//! name, so that a command whose panel or tab is gone does nothing. The
//! table `specs` gives each a name and a title for menus, made for the
//! focused panel and its selected tab.
//!
//! After `rd_cmd` and the panel and tab entries of `RD_CmdTable`
//! (`src/raddbg/raddbg_core.c`, `raddbg.mdesk`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const core = @import("../core/__root__.zig");
const Panel = @import("Panel.zig");
const Tree = @import("Tree.zig");

const Allocator = std.mem.Allocator;
const Dir2 = core.Dir2;
const Id = Panel.Id;
const Side = core.Side;

pub const Command = union(enum) {
    /// `NewPanelLeft` and the rest
    new_panel: struct { panel: Id, dir: Dir2 },
    /// `SplitPanel` from a tab dropped on a split's drop site
    split_with_tab: struct { dst: Id, dir: Dir2, origin: Id, tab: Id },
    close_panel: Id,
    focus_panel: Id,
    next_panel,
    prev_panel,
    /// `FocusTab`; no tab selects none.
    focus_tab: struct { panel: Id, tab: ?Id },
    next_tab,
    prev_tab,
    /// `MoveTabRight`, `MoveTabLeft`
    shift_tab: struct { tab: Id, side: Side },
    /// `MoveView`: after `prev`, or first without one
    move_tab: struct { tab: Id, dst: Id, prev: ?Id },
    /// `BuildTab`; `view` must outlive the queue.
    open_tab: struct { panel: Id, view: []const u8 },
    close_tab: Id,
    /// `TabBarTop`, `TabBarBottom`
    tab_bar_side: struct { panel: Id, side: Side },

    /// Runs the command on `tree`.
    pub fn apply(self: Command, tree: *Tree) Allocator.Error!void {
        switch (self) {
            .new_panel => |c| if (tree.panelFromId(c.panel)) |p| {
                _ = try tree.split(p, c.dir);
            },
            .split_with_tab => |c| {
                const dst = tree.panelFromId(c.dst) orelse return;
                const origin = tree.panelFromId(c.origin) orelse return;
                const tab = tree.tabFromId(c.tab) orelse return;
                if (tab.panel != origin) return;
                try tree.splitWithTab(dst, c.dir, origin, tab);
            },
            .close_panel => |id| if (tree.panelFromId(id)) |p| tree.closePanel(p),
            .focus_panel => |id| if (tree.panelFromId(id)) |p| tree.focusPanel(p),
            .next_panel => tree.cyclePanel(.next),
            .prev_panel => tree.cyclePanel(.prev),
            .focus_tab => |c| if (tree.panelFromId(c.panel)) |p| {
                const tab = if (c.tab) |t| tree.tabFromId(t) orelse return else null;
                if (tab) |t| if (t.panel != p) return;
                tree.focusTab(p, tab);
            },
            .next_tab => tree.cycleTab(.next),
            .prev_tab => tree.cycleTab(.prev),
            .shift_tab => |c| if (tree.tabFromId(c.tab)) |t| try tree.shiftTab(t, c.side),
            .move_tab => |c| {
                const tab = tree.tabFromId(c.tab) orelse return;
                const dst = tree.panelFromId(c.dst) orelse return;
                const prev = if (c.prev) |id| tree.tabFromId(id) orelse return else null;
                if (prev) |p| if (p.panel != dst) return;
                try tree.moveTab(tab, dst, prev);
            },
            .open_tab => |c| if (tree.panelFromId(c.panel)) |p| {
                _ = try tree.openTab(p, c.view);
            },
            .close_tab => |id| if (tree.tabFromId(id)) |t| tree.closeTab(t),
            .tab_bar_side => |c| if (tree.panelFromId(c.panel)) |p| tree.setTabSide(p, c.side),
        }
    }
};

/// A command for a menu: its name, its title, and the command it is for
/// the focused panel and its selected tab, if it applies.
pub const Spec = struct {
    name: []const u8,
    title: []const u8,
    make: *const fn (tree: *const Tree) ?Command,
};

/// The panel commands and the tab commands, in the order of the
/// reference's Panel and Tab menus; an empty name is a divider.
pub const panel_specs = [_]Spec{
    .{ .name = "new_panel_up", .title = "Split Panel Up", .make = newPanel(.up) },
    .{ .name = "new_panel_down", .title = "Split Panel Down", .make = newPanel(.down) },
    .{ .name = "new_panel_right", .title = "Split Panel Right", .make = newPanel(.right) },
    .{ .name = "new_panel_left", .title = "Split Panel Left", .make = newPanel(.left) },
    .{ .name = "close_panel", .title = "Close Panel", .make = closePanel },
    divider,
    .{ .name = "next_panel", .title = "Focus Next Panel", .make = always(.next_panel) },
    .{ .name = "prev_panel", .title = "Focus Previous Panel", .make = always(.prev_panel) },
    divider,
    .{ .name = "tab_bar_top", .title = "Anchor Tab Bar To Top", .make = tabBar(.min) },
    .{ .name = "tab_bar_bottom", .title = "Anchor Tab Bar To Bottom", .make = tabBar(.max) },
};

pub const tab_specs = [_]Spec{
    .{ .name = "close_tab", .title = "Close Tab", .make = closeTab },
    divider,
    .{ .name = "move_tab_left", .title = "Move Tab Left", .make = shiftTab(.min) },
    .{ .name = "move_tab_right", .title = "Move Tab Right", .make = shiftTab(.max) },
    divider,
    .{ .name = "next_tab", .title = "Focus Next Tab", .make = always(.next_tab) },
    .{ .name = "prev_tab", .title = "Focus Previous Tab", .make = always(.prev_tab) },
};

pub const divider: Spec = .{ .name = "", .title = "", .make = always(null) };

fn always(comptime c: ?Command) *const fn (*const Tree) ?Command {
    return struct {
        fn make(_: *const Tree) ?Command {
            return c;
        }
    }.make;
}

fn newPanel(comptime dir: Dir2) *const fn (*const Tree) ?Command {
    return struct {
        fn make(tree: *const Tree) ?Command {
            return .{ .new_panel = .{ .panel = tree.focused.id, .dir = dir } };
        }
    }.make;
}

fn tabBar(comptime side: Side) *const fn (*const Tree) ?Command {
    return struct {
        fn make(tree: *const Tree) ?Command {
            return .{ .tab_bar_side = .{ .panel = tree.focused.id, .side = side } };
        }
    }.make;
}

fn shiftTab(comptime side: Side) *const fn (*const Tree) ?Command {
    return struct {
        fn make(tree: *const Tree) ?Command {
            const t = tree.focused.selected_tab orelse return null;
            return .{ .shift_tab = .{ .tab = t.id, .side = side } };
        }
    }.make;
}

fn closePanel(tree: *const Tree) ?Command {
    return .{ .close_panel = tree.focused.id };
}

fn closeTab(tree: *const Tree) ?Command {
    const t = tree.focused.selected_tab orelse return null;
    return .{ .close_tab = t.id };
}
