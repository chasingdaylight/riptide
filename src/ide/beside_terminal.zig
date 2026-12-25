//! The Output view shown for a build or a run, and the Tests view for a run
//! of the tests. Its tab is selected in its panel, as Visual Studio shows
//! its output when a build starts; but a terminal or an agent's tab that
//! has the focus is not covered by it: the panel is split once and the tab
//! goes to the new half, on the right, where the two views stay for the
//! next time (emanspeaks, #749, #762). The focus stays in the terminal.

const std = @import("std");
const output_view = @import("output_view.zig");
const stop_focus = @import("debugger/stop_focus.zig");
const tests_view = @import("tests_view.zig");
const ui = @import("../ui/__root__.zig");
const view_tabs = @import("view_tabs.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Panel = ui.panels.Panel;
const Tab = ui.panels.Tab;

/// Shows an Output tab, if there is one; the focus stays where it is.
pub fn showOutput(fr: *Frame) Allocator.Error!void {
    const terminal = focusedTerminal(fr);
    const tab = find(fr, output_view.name, terminal) orelse return;
    try show(fr, terminal, tab);
}

/// Shows a Tests tab, made beside the Output view if there is none, and
/// focuses it unless a terminal has the focus.
pub fn showTests(fr: *Frame) Allocator.Error!void {
    const terminal = focusedTerminal(fr) orelse {
        _ = try view_tabs.show(fr, tests_view.name);
        return;
    };
    const tab = find(fr, tests_view.name, terminal) orelse tab: {
        const panel = if (find(fr, output_view.name, terminal)) |o| o.panel else terminal;
        const tabs = panel.tabs.items;
        break :tab try fr.tree.newTab(panel, if (tabs.len > 0) tabs[tabs.len - 1] else null, tests_view.name);
    };
    try show(fr, terminal, tab);
}

/// The focused panel, if the tab it shows is one that keeps the focus.
fn focusedTerminal(fr: *const Frame) ?*Panel {
    const panel = fr.tree.focused;
    const tab = panel.selected_tab orelse return null;
    return if (stop_focus.keepsFocus(tab.view)) panel else null;
}

/// Selects `tab` in its panel, or, where that would cover the tab of
/// `terminal`, beside it.
fn show(fr: *Frame, terminal: ?*Panel, tab: *Tab) Allocator.Error!void {
    const tree = fr.tree;
    const panel = terminal orelse return tree.focusTab(tab.panel, tab);
    if (tab.panel != panel) return tree.focusTab(tab.panel, tab);
    const selected = panel.selected_tab;
    if (half(panel)) |h| {
        try tree.moveTab(tab, h, h.tabs.items[h.tabs.items.len - 1]);
        tree.focusTab(panel, selected);
    } else {
        try tree.splitWithTab(panel, .right, panel, tab);
        fr.panel_frame.split_new = tab.panel.id;
    }
    tree.focusPanel(panel);
}

/// The panel right of `panel`, if one of the two views is there already.
fn half(panel: *const Panel) ?*Panel {
    const parent = panel.parent orelse return null;
    if (parent.split_axis != .x) return null;
    const next = panel.next orelse return null;
    for (next.tabs.items) |t| for ([_][]const u8{ output_view.name, tests_view.name }) |v| {
        if (std.mem.eql(u8, t.view, v)) return next;
    };
    return null;
}

/// The first tab of `view`, one in `last` only where no other panel has one.
fn find(fr: *const Frame, view: []const u8, last: ?*const Panel) ?*Tab {
    var covered: ?*Tab = null;
    var it: ?*Panel = fr.tree.root;
    while (it) |p| : (it = p.nextPre(fr.tree.root)) for (p.tabs.items) |t| {
        if (!std.mem.eql(u8, t.view, view)) continue;
        if (p != last) return t;
        if (covered == null) covered = t;
    };
    return covered;
}
