//! The panels of a window, built each frame from its panel tree: the
//! boundaries between panels, each leaf's tab bar and its selected tab's
//! view, and the commands they ask for, run once the frame is built.
//!
//! After the panel parts of `rd_window_frame` ("panel non-leaf UI",
//! "animate panels", "panel leaf UI"; `src/raddbg/raddbg_core.c`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const Attention = @import("Attention.zig");
const boundaries = @import("boundaries.zig");
const cmds = @import("../commands/__root__.zig");
const commands = @import("commands.zig");
const Drag = @import("Drag.zig");
const core = @import("../core/__root__.zig");
const leaf = @import("leaf.zig");
const menus = @import("menus.zig");
const Panel = @import("Panel.zig");
const TabSettings = @import("TabSettings.zig");
const Tree = @import("Tree.zig");
const View = @import("View.zig");

const Allocator = std.mem.Allocator;
const Bounds = core.Bounds;
const Id = Panel.Id;
const State = core.State;

const Frame = @This();

gpa: Allocator,
tree: *Tree,
rules: []const View.Rule,
states: View.States,
/// Given to every view.
user: ?*anyopaque = null,
/// Where the frame's commands wait; the program's.
queue: *cmds.Queue,
/// The program's table of commands, for the names menus show.
specs: []const cmds.Spec,
/// What the menus' binding buttons read and change; none without it.
bindings: ?cmds.binding_buttons.Context = null,
/// Whether each command can run, and is on; every one can without it.
availability: ?cmds.Availability = null,
frames_alive: u64 = 0,
/// The panels jump to their places instead of moving there once.
layout_reset: bool = true,
last_content: Bounds = .{},
/// The tab being dragged, if one is.
drag: Drag = .{},
/// The tab that waits to be looked at, pulsing.
attention: Attention = .{},
/// A floating view, such as a lister, has the focus; no panel has it.
query_open: bool = false,
/// The floating view of a tab's settings.
tab_settings: TabSettings = .{},
/// The menu bar's keyboard state; no panel has the focus while it is focused.
menu_bar: cmds.MenuBar = .{},
/// The panel a split made since the panels were last built, which grows
/// from where it was split.
split_new: ?Id = null,
/// The panel drawn in front of the others, which fade while it is zoomed:
/// the one zoomed last, kept while the zoom undoes (`panel_hoist_cfg_id`).
hoist: Id = 0,

pub fn init(gpa: Allocator, tree: *Tree, rules: []const View.Rule, queue: *cmds.Queue, specs: []const cmds.Spec) Frame {
    return .{ .gpa = gpa, .tree = tree, .rules = rules, .states = .init(gpa), .queue = queue, .specs = specs };
}

pub fn deinit(self: *Frame) void {
    self.states.deinit();
}

/// Queues the panel command `kind` (`rd_cmd`).
pub fn push(self: *Frame, kind: commands.Kind, regs: cmds.Regs) Allocator.Error!void {
    try self.queue.push(@tagName(kind), regs);
}

/// Queues `run_command` for the command `name`, for the focused panel and
/// its selected tab, as a menu does.
pub fn pushRun(self: *Frame, name: []const u8) Allocator.Error!void {
    var regs = commands.regsFromTree(self.tree);
    regs.cmd_name = name;
    try self.queue.push(cmds.run_command.name, regs);
}

/// Runs `c` if it is `run_command`, a panel or tab command, or a view's
/// command, which opens the view in a new tab of its panel; false for
/// another. Call `pruneStates` after.
pub fn run(self: *Frame, c: cmds.Cmd) Allocator.Error!bool {
    if (try cmds.run_command.run(self.queue, c)) return true;
    // a panel focused takes the keyboard from the menu bar
    if (std.meta.stringToEnum(commands.Kind, c.name)) |kind| switch (kind) {
        .focus_panel, .focus_panel_right, .focus_panel_left, .focus_panel_up, .focus_panel_down => self.menu_bar.leave(),
        else => {},
    };
    if (std.mem.eql(u8, c.name, @tagName(commands.Kind.tab_settings))) {
        self.tab_settings.run(self.tree, self.rules, c.regs);
        return true;
    }
    const next_id = self.tree.next_id;
    if (try commands.run(self.tree, c)) {
        // a split succeeded when it focused a panel it made
        if (isSplit(c.name) and self.tree.focused.id >= next_id) self.split_new = self.tree.focused.id;
        if (isZoom(c.name)) self.hoist = c.regs.panel;
        return true;
    }
    if (View.ruleFromName(self.rules, c.name)) |rule| {
        var regs = c.regs;
        regs.string = rule.name;
        try self.push(.build_tab, regs);
        return true;
    }
    return false;
}

/// Drops the states of the tabs that are gone.
pub fn pruneStates(self: *Frame) void {
    self.states.prune(self.tree);
}

/// Puts `tree` in place of the frame's tree, whose tabs' states go with
/// it, and has the panels jump to their places (`reset_to_default_panels`).
pub fn resetTree(self: *Frame, tree: Tree) void {
    self.states.deinit();
    self.states = .init(self.gpa);
    self.tree.deinit();
    self.tree.* = tree;
    self.drag = .{};
    self.attention = .{};
    self.layout_reset = true;
}

/// Runs the commands queued that are the panels', in order, passing over
/// others, then `pruneStates`.
pub fn applyCommands(self: *Frame) Allocator.Error!void {
    while (self.queue.next()) |c| _ = try self.run(c);
    self.pruneStates();
}

/// Builds the floating view of a tab's settings if it is open, before the
/// panels and the other floating views, which it covers (`TabSettings`).
pub fn buildTabSettings(self: *Frame, ui: *State, content: Bounds, window: Bounds) core.Error!TabSettings.Outcome {
    const ctx: TabSettings.Context = .{ .tree = self.tree, .rules = self.rules, .states = &self.states, .user = self.user, .menu_bar_focused = self.menu_bar.focused };
    return self.tab_settings.build(ui, ctx, content, window);
}

/// Builds the panels in `content`, between `beginBuild` and `endBuild`,
/// with the window's stacks pushed.
pub fn build(self: *Frame, ui: *State, content: Bounds) core.Error!void {
    self.frames_alive += 1;
    self.drag.beginFrame(ui);
    self.attention.beginFrame(self.tree);
    try self.drag.tooltip(self, ui);
    const changing = try boundaries.build(self, ui, content);
    try self.animate(ui, content, changing);
    if (content.max.x > content.min.x and content.max.y > content.min.y) try self.leaves(ui, content, changing);
    try menus.tabMenu(self, ui);
    self.drag.endFrame(ui);
}

/// Builds the leaves: the panel in front first, then the others, which
/// fade out while it is zoomed and in while the zoom undoes.
fn leaves(self: *Frame, ui: *State, content: Bounds, changing: bool) core.Error!void {
    const tree = self.tree;
    if (tree.zoom_root) |z| self.hoist = z.id;
    const zoomed: f32 = if (tree.zoom_root != null) 1 else 0;
    const zoom_t = try ui.animate(.fromString(.zero, "panel_zoom_t"), zoomed, .{ .initial = zoomed });
    const front = tree.panelFromId(self.hoist);
    if (front) |f| {
        var it: ?*Panel = f;
        while (it) |p| : (it = p.nextPre(f)) try leaf.build(self, ui, content, p, changing);
    }
    _ = try ui.push(.transparency, zoom_t);
    defer _ = ui.pop(.transparency);
    var it: ?*Panel = tree.root;
    while (it) |p| : (it = p.nextPre(tree.root)) {
        if (front) |f| if (p.isWithin(f)) continue;
        try leaf.build(self, ui, content, p, changing);
    }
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
        if (self.split_new) |id| if (!reset) if (self.tree.panelFromId(id)) |p| try growFromSplit(ui, content, self.tree, p);
        self.split_new = null;
        var it: ?*Panel = self.tree.root;
        while (it) |p| : (it = p.nextPre(self.tree.root)) {
            _ = try panelRectPct(ui, p, targetPct(content, self.tree, p), reset);
        }
    }
    self.layout_reset = false;
}

fn isZoom(name: []const u8) bool {
    const kind = std.meta.stringToEnum(commands.Kind, name) orelse return false;
    return switch (kind) {
        .zoom_panel, .unzoom_panel, .toggle_zoom_panel => true,
        else => false,
    };
}

fn isSplit(name: []const u8) bool {
    const kind = std.meta.stringToEnum(commands.Kind, name) orelse return false;
    return switch (kind) {
        .new_panel_left, .new_panel_up, .new_panel_right, .new_panel_down, .split_panel => true,
        else => false,
    };
}

/// Starts `panel`'s rectangle as a sliver at the far edge of where the
/// sibling before it is now, or else at the near edge of the one after,
/// so that it grows from the place it was split from (the animation
/// rectangle `SplitPanel` sets up in `rd_frame`).
fn growFromSplit(ui: *State, content: Bounds, tree: *const Tree, panel: *const Panel) core.Error!void {
    const axis = (panel.parent orelse return).split_axis;
    var start = targetPct(content, tree, panel);
    if (panel.prev) |prev| {
        start = try panelRectPct(ui, prev, targetPct(content, tree, prev), false);
        core.axisPtr(&start.min, axis).* = core.axisComponent(start.max, axis);
    }
    if (panel.next) |next| {
        start = try panelRectPct(ui, next, targetPct(content, tree, next), false);
        core.axisPtr(&start.max, axis).* = core.axisComponent(start.min, axis);
    }
    _ = try panelRectPct(ui, panel, start, true);
}

/// `panel`'s place as fractions of the content's size: the zoomed panel
/// fills it, and the panels in it share it.
pub fn targetPct(content: Bounds, tree: *const Tree, panel: *const Panel) Bounds {
    const zoom = tree.zoom_root;
    const in_zoom = if (zoom) |z| panel.isWithin(z) else false;
    const is_zoom = if (zoom) |z| z == panel else false;
    const px = if (is_zoom) content else Panel.targetRect(content, if (in_zoom) tree.navRoot() else tree.root, panel);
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
