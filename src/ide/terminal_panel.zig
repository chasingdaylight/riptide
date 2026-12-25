//! Where a new terminal's tab goes: beside the terminals there are,
//! wherever the user put them, else in the panel along the bottom of the
//! window, across its width and below every other, made if there is none
//! (emanspeaks, #777). The layout file needs no mark for it: the panel is
//! known by its terminal's tab, or by its place.

const std = @import("std");
const file_tabs = @import("file_tabs.zig");
const terminal_view = @import("terminal_view.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Panel = ui.panels.Panel;

/// The share of the window's height a new bottom panel takes: the default
/// layout's for its column of tools.
pub const share = 0.30;

/// The panel for a new terminal. One made is empty; the focus stays where
/// it is.
pub fn get(fr: *Frame) Allocator.Error!*Panel {
    return withTerminal(fr.tree) orelse atBottom(fr) orelse make(fr);
}

/// The focused panel if it has a terminal, else the first that does.
fn withTerminal(tree: *const ui.panels.Tree) ?*Panel {
    if (hasTerminal(tree.focused)) return tree.focused;
    var it: ?*Panel = tree.root;
    while (it) |p| : (it = p.nextPre(tree.root)) if (hasTerminal(p)) return p;
    return null;
}

fn hasTerminal(panel: *const Panel) bool {
    for (panel.tabs.items) |t| for ([_][]const u8{ terminal_view.name, terminal_view.command_name }) |v| {
        if (std.mem.eql(u8, t.view, v)) return true;
    };
    return false;
}

/// The panel along the bottom, or where that is split the first part left
/// empty, as by a terminal closed beside the output; never the one files
/// open in.
fn atBottom(fr: *Frame) ?*Panel {
    const root = fr.tree.root;
    if (root.split_axis != .y) return null;
    const row = root.last orelse return null;
    const files = file_tabs.textPanel(fr);
    if (row.isLeaf()) return if (row == files) null else row;
    var it: ?*Panel = row;
    while (it) |p| : (it = p.nextPre(row)) if (p.isLeaf() and p.tabs.items.len == 0 and p != files) return p;
    return null;
}

fn make(fr: *Frame) Allocator.Error!*Panel {
    const tree = fr.tree;
    const focused = tree.focused;
    const root = tree.root;
    // a root split down already gets one more child
    const above = if (root.split_axis == .y) root.last orelse root else root;
    const new = try tree.split(above, .down);
    tree.focusPanel(focused);
    const rest = (1 - share) / (1 - new.pct_of_parent);
    var it = new.prev;
    while (it) |p| : (it = p.prev) p.pct_of_parent *= rest;
    new.pct_of_parent = share;
    fr.panel_frame.split_new = new.id;
    return new;
}
