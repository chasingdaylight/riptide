//! The views that report the result of a build, a run, a check or a search.
//! The default layout keeps them together in the panel along the bottom of
//! the window (emanspeaks, #792).

const std = @import("std");
const find_view = @import("find_view.zig");
const output_view = @import("output_view.zig");
const problems_view = @import("problems_view.zig");
const tests_view = @import("tests_view.zig");
const Panel = @import("../ui/__root__.zig").panels.Panel;

pub const names = [_][]const u8{ output_view.name, problems_view.name, tests_view.name, find_view.name };

/// Whether `panel` has a tab of one of them.
pub fn has(panel: *const Panel) bool {
    for (panel.tabs.items) |t| for (names) |n| if (std.mem.eql(u8, t.view, n)) return true;
    return false;
}
