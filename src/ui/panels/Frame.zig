//! The panels of a window, built each frame from its panel tree: the
//! boundaries between panels, each leaf's tab bar and its selected tab's
//! view, and the commands they ask for, run once the frame is built.
//!
//! After the panel parts of `rd_window_frame` ("panel non-leaf UI",
//! "animate panels", "panel leaf UI"; `src/raddbg/raddbg_core.c`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const boundaries = @import("boundaries.zig");
const commands = @import("commands.zig");
const Drag = @import("Drag.zig");
const core = @import("../core/__root__.zig");
const leaf = @import("leaf.zig");
const menus = @import("menus.zig");
const Panel = @import("Panel.zig");
const Tree = @import("Tree.zig");
const View = @import("View.zig");

const Allocator = std.mem.Allocator;
const Bounds = core.Bounds;
const Command = commands.Command;
const Id = Panel.Id;
const State = core.State;

const Frame = @This();

gpa: Allocator,
tree: *Tree,
rules: []const View.Rule,
states: View.States,
/// Given to every view.
user: ?*anyopaque = null,
/// Asked for during the frame, run by `applyCommands`.
queue: std.ArrayList(Command) = .empty,
frames_alive: u64 = 0,
/// The panels jump to their places instead of moving there once.
layout_reset: bool = true,
last_content: Bounds = .{},
/// The panel whose add button opened the menu of views.
add_menu_panel: Id = 0,
/// The tab being dragged, if one is.
drag: Drag = .{},

pub fn init(gpa: Allocator, tree: *Tree, rules: []const View.Rule) Frame {
    return .{ .gpa = gpa, .tree = tree, .rules = rules, .states = .init(gpa) };
}

pub fn deinit(self: *Frame) void {
    self.queue.deinit(self.gpa);
    self.states.deinit();
}

/// Queues `c` for `applyCommands` (`rd_cmd`).
pub fn push(self: *Frame, c: Command) Allocator.Error!void {
    try self.queue.append(self.gpa, c);
}

/// Runs the commands queued, in order, and drops the states of the tabs
/// they closed.
pub fn applyCommands(self: *Frame) Allocator.Error!void {
    defer self.queue.clearRetainingCapacity();
    for (self.queue.items) |c| try c.apply(self.tree);
    self.states.prune(self.tree);
}

/// Builds the panels in `content`, between `beginBuild` and `endBuild`,
/// with the window's stacks pushed.
pub fn build(self: *Frame, ui: *State, content: Bounds) core.Error!void {
    self.frames_alive += 1;
    self.drag.beginFrame(ui);
    try self.drag.tooltip(self, ui);
    const changing = try boundaries.build(self, ui, content);
    try self.animate(ui, content, changing);
    if (content.max.x > content.min.x and content.max.y > content.min.y) {
        var it: ?*Panel = self.tree.root;
        while (it) |p| : (it = p.nextPre(self.tree.root)) try leaf.build(self, ui, content, p, changing);
    }
    try menus.tabMenu(self, ui);
    try menus.addTabMenu(self, ui);
    self.drag.endFrame(ui);
}

/// Whether the panels jump to their places this frame rather than move.
pub fn resetting(self: *const Frame, changing: bool) bool {
    return self.layout_reset or self.frames_alive < 5 or changing;
}

/// Moves each panel's rectangle toward its place, as fractions of the
/// content's size ("animate panels").
fn animate(self: *Frame, ui: *State, content: Bounds, changing: bool) core.Error!void {
    const resizing = content.max.x != self.last_content.max.x or content.max.y != self.last_content.max.y;
    self.last_content = content;
    const dim = content.size();
    if (dim.x > 0 and dim.y > 0) {
        const reset = resizing or self.resetting(changing);
        var it: ?*Panel = self.tree.root;
        while (it) |p| : (it = p.nextPre(self.tree.root)) {
            _ = try panelRectPct(ui, p, targetPct(content, self.tree.root, p), reset);
        }
    }
    self.layout_reset = false;
}

/// `panel`'s place as fractions of the content's size.
pub fn targetPct(content: Bounds, root: *const Panel, panel: *const Panel) Bounds {
    const px = Panel.targetRect(content, root, panel);
    const dim = content.size();
    return .{
        .min = .{ .x = px.min.x / dim.x, .y = px.min.y / dim.y },
        .max = .{ .x = px.max.x / dim.x, .y = px.max.y / dim.y },
    };
}

/// `panel`'s rectangle on its way to `target`, both as fractions.
pub fn panelRectPct(ui: *State, panel: *const Panel, target: Bounds, reset: bool) core.Error!Bounds {
    const rate = ui.animation_info.menu_animation_rate;
    const a = ui.buildArena();
    return .{
        .min = .{
            .x = try ui.animate(try .fromPrint(a, .zero, "panel_{d}_x0", .{panel.id}), target.min.x, .{ .initial = target.min.x, .reset = reset, .rate = rate }),
            .y = try ui.animate(try .fromPrint(a, .zero, "panel_{d}_y0", .{panel.id}), target.min.y, .{ .initial = target.min.y, .reset = reset, .rate = rate }),
        },
        .max = .{
            .x = try ui.animate(try .fromPrint(a, .zero, "panel_{d}_x1", .{panel.id}), target.max.x, .{ .initial = target.max.x, .reset = reset, .rate = rate }),
            .y = try ui.animate(try .fromPrint(a, .zero, "panel_{d}_y1", .{panel.id}), target.max.y, .{ .initial = target.max.y, .reset = reset, .rate = rate }),
        },
    };
}
