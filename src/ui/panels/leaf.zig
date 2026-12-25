//! A panel's part of the frame: its rectangles, its drop sites while a tab
//! is dragged, the darkening of a panel not focused, its box with the
//! selected tab's view (or, with no tab, a button that closes the panel),
//! and its tab bar.
//!
//! After the "panel leaf UI" part of `rd_window_frame`
//! (`src/raddbg/raddbg_core.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools. The zoom button is `zoom_button.zig`;
//! the reference's loading overlay and its drops of expressions and files
//! are not here.

const std = @import("std");
const core = @import("../core/__root__.zig");
const drop_sites = @import("drop_sites.zig");
const tab_bar = @import("tab_bar.zig");
const widgets = @import("../widgets/__root__.zig");
const zoom_button = @import("zoom_button.zig");
const Frame = @import("Frame.zig");
const Panel = @import("Panel.zig");
const View = @import("View.zig");

const Bounds = core.Bounds;
const State = core.State;
const flag = core.box_flag;

/// A panel's rectangles this frame.
pub const Rects = struct {
    panel: Bounds,
    tab_bar: Bounds,
    content: Bounds,
    /// The tab bar's room, and what of it the tabs take.
    tab_bar_height: f32,
    tab_height: f32,
};

/// `panel`'s rectangles in `content` this frame, on their way to their
/// place.
pub fn rects(frame: *Frame, ui: *State, content: Bounds, panel: *const Panel) core.Error!Rects {
    const fs = ui.top(.font_size);
    const dim = content.size();
    const pct = try Frame.panelRectPct(ui, panel, Frame.targetPct(content, frame.tree, panel), false);
    var r: Bounds = .{
        .min = .{ .x = pct.min.x * dim.x, .y = pct.min.y * dim.y },
        .max = .{ .x = pct.max.x * dim.x, .y = pct.max.y * dim.y },
    };
    r = r.pad(@floor(-fs * 0.25));
    r = .{ .min = .{ .x = @round(r.min.x), .y = @round(r.min.y) }, .max = .{ .x = @round(r.max.x), .y = @round(r.max.y) } };
    const bar_height = @floor(fs * 3.5);
    const tab_h = @floor(fs * tab_height_em);
    var bar: Bounds = .{ .min = r.min, .max = .{ .x = r.max.x, .y = r.min.y + tab_h } };
    var view: Bounds = .{ .min = .{ .x = r.min.x, .y = r.min.y + tab_h }, .max = r.max };
    if (panel.tab_side == .max) {
        bar.min.y = r.max.y - tab_h;
        bar.max.y = r.max.y;
        view.min.y = r.min.y;
        view.max.y = r.max.y - tab_h;
    }
    return .{
        .panel = r,
        .tab_bar = bar.intersect(r),
        .content = view.intersect(r),
        .tab_bar_height = bar_height,
        .tab_height = tab_h,
    };
}

/// The height of tabs in multiples of the font size (the reference's
/// `tab_height` setting, at its default).
pub const tab_height_em = 3;

/// Builds `panel`'s part of the frame in `content`.
pub fn build(frame: *Frame, ui: *State, content: Bounds, panel: *Panel, changing: bool) core.Error!void {
    const tree = frame.tree;
    const focused = tree.focused == panel and !ui.anyCtxMenuIsOpen() and !frame.query_open and !frame.menu_bar.focused;
    _ = try ui.push(.focus_hot, if (focused) .none else .off);
    _ = try ui.push(.focus_active, if (focused) .none else .off);
    defer _ = ui.pop(.focus_active);
    defer _ = ui.pop(.focus_hot);
    const r = try rects(frame, ui, content, panel);

    // a parent focused on purpose: a border around its children
    if (!panel.isLeaf() and tree.focused == panel) {
        _ = try ui.pushRect(r.panel.pad(ui.top(.font_size) * 0.2));
        defer _ = ui.popRect();
        _ = try ui.setNext(.focus_hot, .on);
        _ = try ui.setNext(.focus_active, .on);
        _ = try ui.buildBoxFromString(flag.clickable | flag.disable_focus_overlay, "###");
    }

    const build_panel = panel.isLeaf() and r.content.max.x > r.content.min.x and
        r.content.max.y > r.content.min.y and ui.top(.transparency) < 0.99;
    if (!build_panel) return;

    try drop_sites.leaf(frame, ui, panel, r.panel);
    const catchall = try drop_sites.catchAll(frame, ui, panel, r.panel);

    // a panel not focused is darker
    if (panel != tree.focused) {
        _ = try ui.pushRect(r.content);
        defer _ = ui.popRect();
        _ = try ui.setNextTag("inactive");
        _ = try ui.buildBoxFromKey(flag.draw_background, .zero);
    }

    // the panel's box, and in it the selected tab's view
    _ = try ui.pushRect(r.content);
    _ = try ui.setNext(.child_layout_axis, .y);
    try ui.pushCornerRadius(0);
    _ = try ui.setNext(.focus_hot, .on);
    _ = try ui.setNext(.focus_active, .on);
    const panel_box = try ui.buildBoxFromPrint(flag.mouse_clickable | flag.clip | flag.draw_border | flag.disable_focus_overlay |
        (if (tree.focused != panel) flag.disable_focus_border else 0), "panel_box_{d}", .{panel.id});
    ui.popCornerRadius();
    _ = ui.popRect();
    {
        _ = try ui.push(.parent, panel_box);
        defer _ = ui.pop(.parent);
        _ = try ui.push(.focus_hot, if (focused) .none else .off);
        _ = try ui.push(.focus_active, if (focused) .none else .off);
        defer _ = ui.pop(.focus_active);
        defer _ = ui.pop(.focus_hot);
        _ = try ui.push(.pref_width, .pct(1, 0));
        defer _ = ui.pop(.pref_width);
        try viewContents(frame, ui, panel, r.content);
    }
    if (ui.signalFromBox(panel_box).pressed()) try frame.push(.focus_panel, .{ .panel = panel.id });
    if (focused) try zoom_button.build(frame, ui, panel, r);

    try tab_bar.build(frame, ui, panel, r, catchall, changing);
}

/// The selected tab's view in `rect`, or, in a panel with no tab that is
/// not the only one, a button that closes it.
fn viewContents(frame: *Frame, ui: *State, panel: *Panel, rect: Bounds) core.Error!void {
    const d = rect.size();
    _ = try ui.setNext(.fixed_width, d.x);
    _ = try ui.setNext(.fixed_height, d.y);
    _ = try ui.setNext(.child_layout_axis, .y);
    const container = try ui.buildBoxFromKey(0, .zero);
    _ = try ui.push(.parent, container);
    defer _ = ui.pop(.parent);

    const tab = panel.selected_tab orelse {
        if (panel.parent != null) try emptyView(frame, ui, panel);
        return;
    };
    const rule = View.ruleFromName(frame.rules, tab.view) orelse return;
    try View.buildAtTabSize(rule, .{ .ui = ui, .rect = rect, .tab = tab, .tree = frame.tree, .states = &frame.states, .user = frame.user });
}

/// A "Close Panel" button in the middle of an empty panel.
fn emptyView(frame: *Frame, ui: *State, panel: *Panel) core.Error!void {
    _ = try ui.setNext(.flags, flag.default_focus_nav);
    _ = try ui.setNext(.focus_hot, .on);
    _ = try ui.setNext(.focus_active, .on);
    _ = try ui.setNext(.pref_width, .pct(1, 0));
    _ = try ui.setNext(.pref_height, .pct(1, 0));
    _ = try ui.setNextTag("weak");
    _ = try ui.namedColumnBegin("empty_view");
    defer _ = ui.namedColumnEnd();
    _ = try ui.spacer(.pct(1, 0));
    {
        _ = try ui.push(.focus_hot, .none);
        _ = try ui.push(.focus_active, .none);
        defer _ = ui.pop(.focus_active);
        defer _ = ui.pop(.focus_hot);
        _ = try ui.setNext(.pref_height, ui.em(3, 1));
        _ = try ui.rowBegin();
        defer _ = ui.rowEnd();
        _ = try ui.spacer(.pct(1, 0));
        _ = try ui.push(.text_alignment, .center);
        _ = try ui.push(.pref_width, ui.em(15, 1));
        try ui.pushCornerRadius(ui.top(.font_size) / 2);
        _ = try ui.pushTag("bad_pop");
        const sig = try widgets.button(ui, "Close Panel");
        _ = ui.popTag();
        ui.popCornerRadius();
        _ = ui.pop(.pref_width);
        _ = ui.pop(.text_alignment);
        if (sig.clicked()) try frame.push(.close_panel, .{ .panel = panel.id });
        _ = try ui.spacer(.pct(1, 0));
    }
    _ = try ui.spacer(.pct(1, 0));
}
