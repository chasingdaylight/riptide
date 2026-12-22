//! The panel tree as text, in the RAD Debugger's config format (metadesk,
//! `rstd.metadesk`): a `window` whose `split_x` says the root splits along
//! x (else along y) and whose `panels` is the root. A panel's children are
//! its child panels, named by their share, its tabs, named by their view
//! (one of them with the child `selected`, any with an `expression` and
//! with its settings, each a child named by the setting holding its value),
//! `tabs_on_bottom`, for the focused panel `selected`, and for the zoomed
//! panel `zoom_root`.
//!
//! Reading after `cfg_panel_tree_from_cfg` (`src/config/config_panels.c`),
//! writing after the config nodes the reference keeps for its panels
//! (`rd_frame`'s panel commands, `src/raddbg/raddbg_core.c`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const metadesk = @import("rstd").metadesk;
const core = @import("../core/__root__.zig");
const Panel = @import("Panel.zig");
const Tree = @import("Tree.zig");

const Allocator = std.mem.Allocator;
const Node = metadesk.Node;
const node = Node.new;

pub const ReadError = Allocator.Error || error{NoPanels};

/// The tree of a layout's `text`. `error.NoPanels` when it has no `window`
/// with `panels`. What else the text says that is not a panel, a tab or an
/// option of one is passed over, as the reference does.
pub fn read(gpa: Allocator, text: []const u8) ReadError!Tree {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const parsed = try metadesk.parseText(arena, "", text);
    const window = parsed.root.childFromString("window") orelse return error.NoPanels;
    const panels = window.childFromString("panels") orelse return error.NoPanels;
    const axis: core.Axis2 = if (window.childFromString("split_x") != null) .x else .y;
    var tree: Tree = try .init(gpa, axis);
    errdefer tree.deinit();
    var focused: ?*Panel = null;
    try readPanel(arena, &tree, panels, tree.root, &focused);
    tree.fixAxes();
    tree.focused = focused orelse tree.root.firstLeaf();
    return tree;
}

/// `panel`'s children, tabs and options from `src`.
fn readPanel(arena: Allocator, tree: *Tree, src: *const Node, panel: *Panel, focused: *?*Panel) ReadError!void {
    var it = src.first;
    while (it) |c| : (it = c.next) {
        const kind = try labelKind(arena, c.string);
        if (kind == .numeric) {
            const child = try tree.newPanel(std.fmt.parseFloat(f32, c.string) catch 0);
            panel.insertChild(panel.last, child);
            try readPanel(arena, tree, c, child, focused);
        } else if (std.mem.eql(u8, c.string, "tabs_on_bottom")) {
            panel.tab_side = .max;
        } else if (std.mem.eql(u8, c.string, "selected")) {
            focused.* = panel;
        } else if (std.mem.eql(u8, c.string, "zoom_root")) {
            tree.zoom_root = panel;
        } else if (kind == .identifier) {
            const tab = try tree.newTab(panel, if (panel.tabs.items.len > 0) panel.tabs.items[panel.tabs.items.len - 1] else null, c.string);
            var o = c.first;
            while (o) |opt| : (o = opt.next) {
                if (std.mem.eql(u8, opt.string, "selected")) {
                    panel.selected_tab = tab;
                    continue;
                }
                const v = opt.first orelse continue;
                const value = try metadesk.escape.raw(arena, v.string);
                if (std.mem.eql(u8, opt.string, "expression")) try tree.setTabExpr(tab, value) else try tree.setTabSetting(tab, opt.string, value);
            }
        }
    }
}

/// What `string` reads as, when it is one token.
fn labelKind(arena: Allocator, string: []const u8) Allocator.Error!enum { numeric, identifier, other } {
    const t = try metadesk.tokenize(arena, string);
    if (t.tokens.len != 1) return .other;
    if (t.tokens[0].has(metadesk.token_flag.numeric)) return .numeric;
    if (t.tokens[0].has(metadesk.token_flag.identifier)) return .identifier;
    return .other;
}

/// `tree` as a layout's text, which `read` reads back.
pub fn write(gpa: Allocator, tree: *const Tree) Allocator.Error![]u8 {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const window = try node(arena, null, "window");
    if (tree.root.split_axis == .x) _ = try node(arena, window, "split_x");
    try writePanel(arena, tree, tree.root, try node(arena, window, "panels"));
    return metadesk.text(gpa, window);
}

/// `panel`'s child panels, tabs and options under `dst`.
fn writePanel(arena: Allocator, tree: *const Tree, panel: *const Panel, dst: *Node) Allocator.Error!void {
    var it = panel.first;
    while (it) |c| : (it = c.next) {
        // as the reference's `%f`
        try writePanel(arena, tree, c, try node(arena, dst, try arena.print("{d:.6}", .{c.pct_of_parent})));
    }
    for (panel.tabs.items) |t| {
        const n = try node(arena, dst, t.view);
        if (t.expr.len != 0) _ = try node(arena, try node(arena, n, "expression"), t.expr);
        for (t.settings.items) |s| _ = try node(arena, try node(arena, n, s.name), s.value);
        if (panel.selected_tab == t) _ = try node(arena, n, "selected");
    }
    if (panel.tab_side == .max) _ = try node(arena, dst, "tabs_on_bottom");
    if (tree.focused == panel) _ = try node(arena, dst, "selected");
    if (tree.zoom_root == panel) _ = try node(arena, dst, "zoom_root");
}
