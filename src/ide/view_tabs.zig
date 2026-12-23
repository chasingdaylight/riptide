//! A view's tab shown: the Find Results and the Tests views open beside
//! the Output view, as Visual Studio docks its tool windows together.

const std = @import("std");
const output_view = @import("output_view.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Panel = ui.panels.Panel;
const Tab = ui.panels.Tab;

/// The first tab of the view `view`, or a new one in the Output view's
/// panel, or the focused one if there is none; selected, its panel focused.
pub fn show(fr: *Frame, view: []const u8) Allocator.Error!*Tab {
    var it: ?*Panel = fr.tree.root;
    var home: ?*Panel = null;
    while (it) |p| : (it = p.nextPre(fr.tree.root)) for (p.tabs.items) |t| {
        if (std.mem.eql(u8, t.view, view)) {
            fr.tree.focusTab(p, t);
            fr.tree.focusPanel(p);
            return t;
        }
        if (home == null and std.mem.eql(u8, t.view, output_view.name)) home = p;
    };
    return openIn(fr, home orelse fr.tree.focused, view);
}

/// A new tab of the view `view` in the Output view's panel, or the
/// focused one if there is none; selected, its panel focused.
pub fn open(fr: *Frame, view: []const u8) Allocator.Error!*Tab {
    return openIn(fr, outputPanel(fr) orelse fr.tree.focused, view);
}

/// The panel with the Output view, if there is one.
pub fn outputPanel(fr: *const Frame) ?*Panel {
    var it: ?*Panel = fr.tree.root;
    while (it) |p| : (it = p.nextPre(fr.tree.root)) for (p.tabs.items) |t| {
        if (std.mem.eql(u8, t.view, output_view.name)) return p;
    };
    return null;
}

fn openIn(fr: *Frame, panel: *Panel, view: []const u8) Allocator.Error!*Tab {
    const t = try fr.tree.openTab(panel, view);
    fr.tree.focusPanel(panel);
    return t;
}
