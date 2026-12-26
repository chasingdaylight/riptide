//! What the frame keeps that is only data, as data to write (#787): the
//! font size, the tabs that last had the focus, the Output view's text,
//! the status bar's line and what the parts beside it hold (`found.zig`,
//! `project.zig`). The settings are in the user's file's text
//! (`Frame.userText`), which the new frame is made with; the panels, the
//! texts and what runs have written forms of their own.

const std = @import("std");
const rstd = @import("rstd");
const ui = @import("../../ui/__root__.zig");
const disk_changes = @import("../disk_changes.zig");
const fields = @import("fields.zig");
const found = @import("found.zig");
const output_mod = @import("../output.zig");
const packages_mod = @import("../packages.zig");
const problems = @import("../problems.zig");
const project_form = @import("project.zig");
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;
const Id = ui.panels.Panel.Id;
const Language = @typeInfo(@FieldType(packages_mod.Packages, "suggested")).optional.child;

/// `output.Output`.
pub const Output = struct {
    text: rstd.text.Saved = .{},
    runs: u64 = 0,
    shown: usize = 0,
    ended: bool = true,

    pub fn take(arena: Allocator, o: *const output_mod.Output) Allocator.Error!Output {
        return .{ .text = try .take(arena, &o.buf), .runs = o.runs, .shown = o.shown, .ended = o.ended };
    }

    pub fn put(self: *const Output, o: *output_mod.Output) rstd.text.Saved.Error!void {
        const buf = try self.text.make(o.buf.gpa);
        o.buf.deinit();
        o.* = .{ .buf = buf, .runs = self.runs, .shown = self.shown, .ended = self.ended };
    }
};

/// The panels, tabs and views that had the focus, by ID.
pub const Focus = struct {
    text_panel: Id = 0,
    text_tab: Id = 0,
    design_tab: Id = 0,
    agent_tab: Id = 0,
    undo_tree_design: bool = false,
    /// The tab that pulses until it is gone to.
    attention: Id = 0,

    pub fn take(fr: *const Frame) Focus {
        return .{
            .text_panel = fr.last_text_panel,
            .text_tab = fr.last_text_tab,
            .design_tab = fr.last_design_tab,
            .agent_tab = fr.last_agent_tab,
            .undo_tree_design = fr.undo_tree_design,
            .attention = fr.panel_frame.attention.tab,
        };
    }

    pub fn put(self: *const Focus, fr: *Frame) void {
        fr.last_text_panel = self.text_panel;
        fr.last_text_tab = self.text_tab;
        fr.last_design_tab = self.design_tab;
        fr.last_agent_tab = self.agent_tab;
        fr.undo_tree_design = self.undo_tree_design;
        fr.panel_frame.attention.tab = self.attention;
    }
};

/// What the Git view's fields are emptied by (`git_actions.Writes`).
pub const GitWrites = struct { messages_done: u64 = 0, branches_made: u64 = 0, done: u64 = 0 };

/// `packages_mod.Packages`, whose index and store are read again.
pub const Packages = struct {
    fetched: bool = false,
    offered: []const Language = &.{},
    suggested: ?Language = null,
};

font_size: f32 = 11,
last_dpi: f32 = 0,
frames_alive: u64 = 0,
focus: Focus = .{},
project: ?project_form.Project = null,
output: Output = .{},
/// The problem gone to last, in the list of all.
problem: ?usize = null,
places: found.Places = .{},
find: found.Find = .{},
tests: found.Tests = .{},
git_writes: GitWrites = .{},
changes: found.Changes = .{},
/// The breakpoint whose files Map Source Folder lists.
maps_listed: usize = 0,
user_unsaved: bool = false,
packages: Packages = .{},
disk_checked: u64 = 0,
terminal_watch: disk_changes.Watch = .{},
status: []const u8 = "Ready",

const Saved = @This();

/// `fr`'s data in `arena`; strings are the frame's own.
pub fn take(arena: Allocator, fr: *const Frame) Allocator.Error!Saved {
    var offered: std.ArrayList(Language) = .empty;
    var it = fr.packages.offered.iterator();
    while (it.next()) |l| try offered.append(arena, l);
    return .{
        .font_size = fr.font_size,
        .last_dpi = fr.last_dpi,
        .frames_alive = fr.panel_frame.frames_alive,
        .focus = .take(fr),
        .project = try project_form.take(arena, &fr.projects),
        .output = try .take(arena, &fr.output),
        .problem = if (fr.problem_cursor.generation == fr.problem_list.generation) fr.problem_cursor.index else null,
        .places = .take(&fr.history),
        .find = .take(&fr.find),
        .tests = try .take(arena, &fr.tests),
        .git_writes = .{ .messages_done = fr.git_writes.messages_done, .branches_made = fr.git_writes.branches_made, .done = fr.git_writes.done },
        .changes = .take(&fr.agent_changes),
        .maps_listed = fr.user_path_maps.listed,
        .user_unsaved = fr.user_unsaved,
        .packages = .{ .fetched = fr.packages.fetched, .offered = offered.items, .suggested = fr.packages.suggested },
        .disk_checked = fr.disk_checked,
        .terminal_watch = fr.terminal_watch,
        .status = fr.status,
    };
}

/// Fills `fr`, a new frame made with the user's file's text, before its
/// first build. The problem gone to is `putProblem`'s.
pub fn put(self: *const Saved, fr: *Frame, io: std.Io) rstd.text.Saved.Error!void {
    fr.font_size = self.font_size;
    fr.last_dpi = self.last_dpi;
    fr.panel_frame.frames_alive = self.frames_alive;
    self.focus.put(fr);
    if (self.project) |*p| try project_form.make(p, io, &fr.projects);
    try self.output.put(&fr.output);
    try self.places.put(&fr.history);
    try self.find.put(&fr.find);
    try self.tests.put(&fr.tests);
    fr.git_writes.messages_done = self.git_writes.messages_done;
    fr.git_writes.branches_made = self.git_writes.branches_made;
    fr.git_writes.done = self.git_writes.done;
    try self.changes.put(&fr.agent_changes);
    fr.user_path_maps.listed = self.maps_listed;
    fr.user_unsaved = self.user_unsaved;
    fr.packages.fetched = self.packages.fetched;
    for (self.packages.offered) |l| fr.packages.offered.insert(l);
    fr.packages.suggested = self.packages.suggested;
    fr.disk_checked = self.disk_checked;
    fr.terminal_watch = self.terminal_watch;
    fr.setStatus(self.status);
}

/// Chooses the problem gone to last, once all that has problems is made.
pub fn putProblem(self: *const Saved, fr: *Frame) Allocator.Error!void {
    const index = self.problem orelse return;
    if (index >= (try problems.list(fr)).len) return;
    fr.problem_cursor = .{ .generation = fr.problem_list.generation, .index = index };
}
