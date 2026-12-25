//! The Output view shown for a build or a run. Its tab is selected in its
//! panel, as Visual Studio shows its output when a build starts; but a
//! terminal or an agent's tab that has the focus is not covered by it: the
//! panel is split and the Output tab goes to the new half, on the right,
//! where it stays for the next build (emanspeaks, #749). The focus stays
//! where it is.

const std = @import("std");
const output_view = @import("output_view.zig");
const stop_focus = @import("debugger/stop_focus.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Panel = ui.panels.Panel;
const Tab = ui.panels.Tab;

/// Shows an Output tab, if there is one.
pub fn show(fr: *Frame) Allocator.Error!void {
    const tree = fr.tree;
    const panel = tree.focused;
    const keeps = if (panel.selected_tab) |t| stop_focus.keepsFocus(t.view) else false;
    // one the terminal's panel does not have covers nothing
    const covers = if (keeps) panel else null;
    const tab = find(fr, covers) orelse find(fr, null) orelse return;
    if (tab.panel != covers) return tree.focusTab(tab.panel, tab);
    try tree.splitWithTab(panel, .right, panel, tab);
    fr.panel_frame.split_new = tab.panel.id;
    tree.focusPanel(panel);
}

/// The first Output tab in a panel other than `except`.
fn find(fr: *const Frame, except: ?*const Panel) ?*Tab {
    var it: ?*Panel = fr.tree.root;
    while (it) |p| : (it = p.nextPre(fr.tree.root)) {
        if (p == except) continue;
        for (p.tabs.items) |t| if (std.mem.eql(u8, t.view, output_view.name)) return t;
    }
    return null;
}
