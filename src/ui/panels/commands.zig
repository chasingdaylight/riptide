//! The panel and tab commands: their entries in a table of commands, the
//! lists of them the Panel and Tab menus show, and how each runs on a
//! panel tree by the IDs its parameters name, so that a command whose
//! panel or tab is gone does nothing.
//!
//! After the panel and tab entries of `RD_CmdTable`
//! (`src/raddbg/raddbg.mdesk`), the Panel and Tab menus and the panel and
//! tab cases of `rd_frame` (`src/raddbg/raddbg_core.c`), commit d33d0a49
//! of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

// cspell:ignore unzoom unzooms -- the reference's command name

const std = @import("std");
const cmds = @import("../commands/__root__.zig");
const core = @import("../core/__root__.zig");
const Panel = @import("Panel.zig");
const Tree = @import("Tree.zig");

const Allocator = std.mem.Allocator;
const Cmd = cmds.Cmd;
const Dir2 = core.Dir2;
const Regs = cmds.Regs;
const Spec = cmds.Spec;

/// The commands; each is queued by its tag's name.
pub const Kind = enum {
    reset_to_default_panels,
    new_panel_left,
    new_panel_up,
    new_panel_right,
    new_panel_down,
    split_panel,
    next_panel,
    prev_panel,
    focus_panel,
    focus_panel_right,
    focus_panel_left,
    focus_panel_up,
    focus_panel_down,
    zoom_panel,
    unzoom_panel,
    toggle_zoom_panel,
    close_panel,
    focus_tab,
    next_tab,
    prev_tab,
    move_tab_right,
    move_tab_left,
    build_tab,
    close_tab,
    move_view,
    tab_bar_top,
    tab_bar_bottom,
    tab_settings,
};

/// Their entries, in the order of the reference's table.
pub const specs = [_]Spec{
    .{ .name = "reset_to_default_panels", .display_name = "Reset To Default Panel Layout", .icon = .window, .description = "Resets the window to the default panel layout.", .search_tags = "panel" },
    .{ .name = "new_panel_left", .display_name = "Split Panel Left", .icon = .x_split, .description = "Creates a new panel to the left of the active panel.", .search_tags = "panel" },
    .{ .name = "new_panel_up", .display_name = "Split Panel Up", .icon = .y_split, .description = "Creates a new panel at the top of the active panel.", .search_tags = "panel" },
    .{ .name = "new_panel_right", .display_name = "Split Panel Right", .icon = .x_split, .description = "Creates a new panel to the right of the active panel.", .search_tags = "panel" },
    .{ .name = "new_panel_down", .display_name = "Split Panel Down", .icon = .y_split, .description = "Creates a new panel at the bottom of the active panel.", .search_tags = "panel" },
    .{ .name = "split_panel", .display_name = "Split Panel", .description = "Creates a new panel in a given direction, and moves a tab to it, if specified.", .list_in_ui = false },
    .{ .name = "next_panel", .display_name = "Focus Next Panel", .icon = .right_arrow, .description = "Cycles the active panel forward." },
    .{ .name = "prev_panel", .display_name = "Focus Previous Panel", .icon = .left_arrow, .description = "Cycles the active panel backwards." },
    .{ .name = "focus_panel", .display_name = "Focus Panel", .description = "Focuses a new panel.", .list_in_ui = false },
    .{ .name = "focus_panel_right", .display_name = "Focus Panel Right", .icon = .right_arrow, .description = "Focuses a panel rightward of the currently focused panel." },
    .{ .name = "focus_panel_left", .display_name = "Focus Panel Left", .icon = .left_arrow, .description = "Focuses a panel leftward of the currently focused panel." },
    .{ .name = "focus_panel_up", .display_name = "Focus Panel Up", .icon = .up_arrow, .description = "Focuses a panel upward of the currently focused panel." },
    .{ .name = "focus_panel_down", .display_name = "Focus Panel Down", .icon = .down_arrow, .description = "Focuses a panel downward of the currently focused panel." },
    .{ .name = "zoom_panel", .display_name = "Zoom Panel", .icon = .window, .description = "Zooms a panel, making it occupy the entire window." },
    .{ .name = "unzoom_panel", .display_name = "Unzoom Panel", .icon = .window, .description = "Unzooms the currently zoomed panel." },
    .{ .name = "toggle_zoom_panel", .display_name = "Toggle Panel Zoom", .icon = .window, .description = "Zooms a panel, making it occupy the entire window, or unzooms it, if already zoomed." },
    .{ .name = "close_panel", .display_name = "Close Panel", .icon = .close_panel, .description = "Closes the currently active panel." },
    .{ .name = "focus_tab", .display_name = "Focus Tab", .description = "Focuses the passed tab within its containing panel.", .list_in_ui = false },
    .{ .name = "next_tab", .display_name = "Focus Next Tab", .icon = .right_arrow, .description = "Focuses the next tab on the active panel." },
    .{ .name = "prev_tab", .display_name = "Focus Previous Tab", .icon = .left_arrow, .description = "Focuses the previous tab on the active panel." },
    .{ .name = "move_tab_right", .display_name = "Move Tab Right", .icon = .right_arrow, .description = "Moves the selected tab right one slot." },
    .{ .name = "move_tab_left", .display_name = "Move Tab Left", .icon = .left_arrow, .description = "Moves the selected tab left one slot." },
    .{ .name = "build_tab", .display_name = "Build Tab", .description = "Opens a new tab with the parameterized view specification.", .list_in_ui = false },
    .{ .name = "close_tab", .display_name = "Close Tab", .icon = .x, .description = "Closes the currently opened tab." },
    .{ .name = "move_view", .display_name = "Move View", .description = "Moves a view to a new panel.", .list_in_ui = false },
    .{ .name = "tab_bar_top", .display_name = "Anchor Tab Bar To Top", .icon = .up_arrow, .description = "Anchors a panel's tab bar to the top of the panel." },
    .{ .name = "tab_bar_bottom", .display_name = "Anchor Tab Bar To Bottom", .icon = .down_arrow, .description = "Anchors a panel's tab bar to the bottom of the panel." },
    .{ .name = "tab_settings", .display_name = "Selected Tab Settings", .icon = .gear, .description = "Opens settings for a tab.", .search_tags = "view,options" },
};

comptime {
    for (specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

/// The Panel menu's commands, an empty name a divider.
pub const panel_menu = [_][]const u8{
    "new_panel_up", "new_panel_down", "new_panel_right", "new_panel_left", "close_panel",             "",
    "next_panel",   "prev_panel",     "",                "zoom_panel",     "unzoom_panel",            "toggle_zoom_panel",
    "",             "tab_bar_top",    "tab_bar_bottom",  "",               "reset_to_default_panels",
};

/// The letters of the Panel menu's commands, the reference's.
pub const panel_menu_codepoints = [_]u21{ 'u', 'd', 'r', 'l', 'o', 0, 'n', 'p', 0, 'z', 'm', 't', 0, 0, 0, 0, 0 };

/// The Tab menu's commands, an empty name a divider.
pub const tab_menu = [_][]const u8{ "close_tab", "", "move_tab_left", "move_tab_right", "", "next_tab", "prev_tab", "", "tab_settings" };

/// The letters of the Tab menu's commands, the reference's.
pub const tab_menu_codepoints = [_]u21{ 'c', 0, 'l', 'r', 0, 'n', 'p', 0, 's' };

comptime {
    std.debug.assert(panel_menu.len == panel_menu_codepoints.len and tab_menu.len == tab_menu_codepoints.len);
}

/// What a command is run with by default: the focused panel and its
/// selected tab (`rd_regs`).
pub fn regsFromTree(tree: *const Tree) Regs {
    const tab = tree.focused.selected_tab;
    return .{ .panel = tree.focused.id, .tab = if (tab) |t| t.id else 0, .view = if (tab) |t| t.id else 0 };
}

/// Runs `cmd` on `tree` if it is a panel or tab command; false otherwise.
/// `reset_to_default_panels` and `tab_settings` are the frame's, which has
/// the default layout and the tab settings.
pub fn run(tree: *Tree, cmd: Cmd) Allocator.Error!bool {
    const kind = std.meta.stringToEnum(Kind, cmd.name) orelse return false;
    const r = cmd.regs;
    switch (kind) {
        .reset_to_default_panels, .tab_settings => return false,
        .new_panel_left => try newPanel(tree, r.panel, .left),
        .new_panel_up => try newPanel(tree, r.panel, .up),
        .new_panel_right => try newPanel(tree, r.panel, .right),
        .new_panel_down => try newPanel(tree, r.panel, .down),
        .split_panel => try splitPanel(tree, r),
        .next_panel => tree.cyclePanel(.next),
        .prev_panel => tree.cyclePanel(.prev),
        .focus_panel => if (tree.panelFromId(r.panel)) |p| tree.focusPanel(p),
        .focus_panel_right => focusToward(tree, .right),
        .focus_panel_left => focusToward(tree, .left),
        .focus_panel_up => focusToward(tree, .up),
        .focus_panel_down => focusToward(tree, .down),
        .zoom_panel, .unzoom_panel, .toggle_zoom_panel => zoom(tree, kind, r.panel),
        .close_panel => if (tree.panelFromId(r.panel)) |p| tree.closePanel(p),
        .focus_tab => focusTab(tree, r),
        .next_tab => tree.cycleTab(.next),
        .prev_tab => tree.cycleTab(.prev),
        .move_tab_right => if (tree.tabFromId(r.tab)) |t| try tree.shiftTab(t, .max),
        .move_tab_left => if (tree.tabFromId(r.tab)) |t| try tree.shiftTab(t, .min),
        .build_tab => if (tree.panelFromId(r.panel)) |p| {
            _ = try tree.openTab(p, r.string);
        },
        .close_tab => if (tree.tabFromId(r.tab)) |t| tree.closeTab(t),
        .move_view => try moveView(tree, r),
        .tab_bar_top => if (tree.panelFromId(r.panel)) |p| tree.setTabSide(p, .min),
        .tab_bar_bottom => if (tree.panelFromId(r.panel)) |p| tree.setTabSide(p, .max),
    }
    return true;
}

/// Unzooms the panel zoomed, then zooms `panel` for `zoom_panel`, and for
/// `toggle_zoom_panel` when none was. The reference zooms for
/// `unzoom_panel` too when none was; here it only unzooms.
fn zoom(tree: *Tree, kind: Kind, panel: u64) void {
    const was_zoomed = tree.zoom_root != null;
    tree.zoom_root = null;
    const zooms = switch (kind) {
        .zoom_panel => true,
        .toggle_zoom_panel => !was_zoomed,
        else => false,
    };
    if (zooms) tree.zoom_root = tree.panelFromId(panel);
}

fn focusToward(tree: *Tree, dir: Dir2) void {
    if (tree.panelToward(dir)) |p| tree.focusPanel(p);
}

fn newPanel(tree: *Tree, panel: u64, dir: Dir2) Allocator.Error!void {
    const p = tree.panelFromId(panel) orelse return;
    _ = try tree.split(p, dir);
}

/// `split_panel` with a tab: `view` leaves `panel` for the new panel.
fn splitPanel(tree: *Tree, r: Regs) Allocator.Error!void {
    const dst = tree.panelFromId(r.dst_panel) orelse return;
    const dir = r.dir2 orelse return;
    const origin = tree.panelFromId(r.panel) orelse return;
    const tab = tree.tabFromId(r.view) orelse return;
    if (tab.panel != origin) return;
    try tree.splitWithTab(dst, dir, origin, tab);
}

/// No tab selects none.
fn focusTab(tree: *Tree, r: Regs) void {
    const p = tree.panelFromId(r.panel) orelse return;
    const tab = if (r.tab != 0) tree.tabFromId(r.tab) orelse return else null;
    if (tab) |t| if (t.panel != p) return;
    tree.focusTab(p, tab);
}

/// `view` to `dst_panel` after `prev_tab`, or first without one.
fn moveView(tree: *Tree, r: Regs) Allocator.Error!void {
    const tab = tree.tabFromId(r.view) orelse return;
    const dst = tree.panelFromId(r.dst_panel) orelse return;
    const prev = if (r.prev_tab != 0) tree.tabFromId(r.prev_tab) orelse return else null;
    if (prev) |p| if (p.panel != dst) return;
    try tree.moveTab(tab, dst, prev);
}
