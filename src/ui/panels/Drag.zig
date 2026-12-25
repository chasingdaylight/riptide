//! A tab being dragged: it begins once a tab is dragged 10 pixels, drops
//! when the left button is let go and is canceled by the cancel action;
//! meanwhile a tooltip with the tab's title and a preview of its view
//! follows the mouse.
//!
//! After `rd_drag_is_active`, `rd_drag_begin`, `rd_drag_drop`,
//! `rd_drag_kill`, the drop's kickoff in `rd_frame`, and the "drag/drop
//! visualization tooltips" and "drag/drop cancelling" parts of
//! `rd_window_frame` (`src/raddbg/raddbg_core.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const core = @import("../core/__root__.zig");
const Frame = @import("Frame.zig");
const Panel = @import("Panel.zig");
const View = @import("View.zig");

const Id = Panel.Id;
const State = core.State;
const flag = core.box_flag;

const Drag = @This();

state: enum { none, dragging, dropping } = .none,
/// The panel the tab is dragged from, and the tab.
panel: Id = 0,
tab: Id = 0,

/// `rd_drag_is_active`
pub fn isActive(self: Drag) bool {
    return self.state != .none;
}

/// Whether `tab` is the one dragged.
pub fn isTab(self: Drag, tab: Id) bool {
    return self.isActive() and self.tab == tab;
}

/// `rd_drag_begin`
pub fn begin(self: *Drag, panel: Id, tab: Id) void {
    if (self.isActive()) return;
    self.* = .{ .state = .dragging, .panel = panel, .tab = tab };
}

/// Whether the tab is dropped now; only the first to ask is told so
/// (`rd_drag_drop`).
pub fn drop(self: *Drag) bool {
    if (self.state != .dropping) return false;
    self.state = .none;
    return true;
}

/// `rd_drag_kill`
pub fn kill(self: *Drag) void {
    self.state = .none;
}

/// At a frame's start: the left button let go drops what is dragged.
pub fn beginFrame(self: *Drag, ui: *State) void {
    if (!self.isActive()) return;
    const left = core.MouseButton.left.key();
    for (ui.events.nodes.items) |n| {
        if (n.v.kind == .release and n.v.key == left) self.state = .dropping;
    }
}

/// At a frame's end: the cancel action stops the drag, and a drop no site
/// took is over.
pub fn endFrame(self: *Drag, ui: *State) void {
    if (self.isActive() and ui.slotPress(.cancel)) {
        self.kill();
        ui.killAction();
    }
    if (self.state == .dropping) self.state = .none;
}

/// The tooltip of the tab dragged: its title over a preview of its view.
pub fn tooltip(self: Drag, frame: *Frame, ui: *State) core.Error!void {
    if (!self.isActive()) return;
    const tab = frame.tree.tabFromId(self.tab) orelse return;
    const rule = View.ruleFromName(frame.rules, tab.view);
    const main_width = ui.top(.pref_width);
    const main_height = ui.top(.pref_height);
    const main_align = ui.top(.text_alignment);
    try ui.tooltipBegin();
    _ = try ui.push(.pref_width, main_width);
    _ = try ui.push(.pref_height, main_height);
    _ = try ui.push(.text_alignment, main_align);
    ui.tooltip_can_overflow_window = true;
    _ = try ui.setNext(.pref_width, ui.em(60, 1));
    _ = try ui.setNext(.pref_height, ui.em(40, 1));
    _ = try ui.setNext(.child_layout_axis, .y);
    const container = try ui.buildBoxFromKey(0, .zero);
    {
        _ = try ui.push(.parent, container);
        defer _ = ui.pop(.parent);
        _ = try ui.rowBegin();
        _ = try ui.push(.pref_width, .textDim(10, 1));
        const name = try ui.buildBoxFromKey(flag.draw_text, .zero);
        try ui.equipDisplayString(name, if (rule) |r| r.title else tab.view);
        _ = ui.pop(.pref_width);
        _ = ui.rowEnd();
        _ = try ui.setNext(.pref_width, .pct(1, 0));
        _ = try ui.setNext(.pref_height, .pct(1, 0));
        _ = try ui.setNext(.child_layout_axis, .y);
        const preview = try ui.buildBoxFromString(flag.draw_border | flag.draw_background | flag.clip, "###view_preview_container");
        _ = try ui.push(.parent, preview);
        defer _ = ui.pop(.parent);
        _ = try ui.push(.focus_hot, .off);
        defer _ = ui.pop(.focus_hot);
        _ = try ui.push(.focus_active, .off);
        defer _ = ui.pop(.focus_active);
        _ = try ui.push(.pref_width, .pct(1, 0));
        defer _ = ui.pop(.pref_width);
        if (rule) |r| try View.buildAtTabSize(r, .{ .ui = ui, .rect = preview.rect, .tab = tab, .tree = frame.tree, .states = &frame.states, .user = frame.user, .preview = true });
    }
    _ = ui.pop(.text_alignment);
    _ = ui.pop(.pref_height);
    _ = ui.pop(.pref_width);
    try ui.tooltipEnd();
}
