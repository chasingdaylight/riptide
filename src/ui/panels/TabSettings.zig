//! A tab's settings: a floating view in the place of the lister, of the
//! rows its view's rule builds, opened by `tab_settings`, which the gear
//! button of the selected tab of the focused panel queues.
//!
//! After `RD_CmdKind_TabSettings` (a lister of big rows on the query
//! `config.$<tab>`) and "build all floating views" in `rd_window_frame`
//! (`src/raddbg/raddbg_core.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools. The reference lists the tab's
//! settings by its schema, as watch rows; here its view builds them.

const std = @import("std");
const cmds = @import("../commands/__root__.zig");
const core = @import("../core/__root__.zig");
const widgets = @import("../widgets/__root__.zig");
const Panel = @import("Panel.zig");
const Tree = @import("Tree.zig");
const View = @import("View.zig");

const Bounds = core.Bounds;
const State = core.State;
const flag = core.box_flag;

const TabSettings = @This();

open: bool = false,
/// The tab whose settings are shown.
tab: Panel.Id = 0,
/// The box whose command opened the view (`regs.ui_key`).
opener: core.Key = .zero,
/// The opening animation starts over at the next build.
reset_open: bool = false,
/// Set in the frame a press outside closed the view, until the next.
closed_by_press: bool = false,

/// The rule of `tab`'s view, if it has settings.
pub fn settingsOf(rules: []const View.Rule, tab: *const Panel.Tab) ?View.Settings {
    const rule = View.ruleFromName(rules, tab.view) orelse return null;
    return rule.settings;
}

/// Opens the settings of the tab `regs.tab`, or of the focused panel's
/// selected tab for none; a tab whose view has none opens nothing. The
/// press on the box that opened them, which closed them, leaves them
/// closed, as the reference cancels the query of the button pressed again.
pub fn run(self: *TabSettings, tree: *const Tree, rules: []const View.Rule, regs: cmds.Regs) void {
    const reopened = self.closed_by_press and !regs.ui_key.eql(.zero) and regs.ui_key.eql(self.opener);
    self.closed_by_press = false;
    if (reopened) return;
    const tab = (if (regs.tab != 0) tree.tabFromId(regs.tab) else tree.focused.selected_tab) orelse return;
    if (settingsOf(rules, tab) == null) return;
    self.* = .{ .open = true, .tab = tab.id, .opener = regs.ui_key, .reset_open = true };
}

/// What the view's rows are given besides the tab.
pub const Context = struct {
    tree: *const Tree,
    rules: []const View.Rule,
    states: *View.States,
    user: ?*anyopaque,
    /// The menu bar has the keyboard; the view has it not meanwhile.
    menu_bar_focused: bool = false,
};

/// Builds the view if it is open, early in the frame so that it takes the
/// events first: a title, then the rows, in the lister's place in
/// `content`, inside `window`, with the rest of `content` darkened. A
/// press outside or the cancel action closes it, as does its tab going.
pub fn build(self: *TabSettings, ui: *State, ctx: Context, content: Bounds, window: Bounds) core.Error!void {
    if (!self.open) {
        self.closed_by_press = false;
        return;
    }
    const tab = ctx.tree.tabFromId(self.tab) orelse return self.close();
    const settings = settingsOf(ctx.rules, tab) orelse return self.close();
    const fs = ui.top(.font_size);
    const row_h = @floor(fs * View.settings_row_ems);
    const rows_h = row_h * @as(f32, @floatFromInt(settings.rows));
    const pad = @floor(fs * 0.5);
    const rect = widgets.insideWindow(cmds.Lister.queryRect(content, row_h + rows_h + pad * 2), window);
    const slow_rate = 1 - std.math.pow(f32, 2, -50 * ui.dt());
    const open_t = try ui.animate(.fromString(.zero, "floating_view_open_tab_settings"), 1, .{ .rate = slow_rate, .reset = self.reset_open });
    self.reset_open = false;

    const focus: core.FocusKind = if (ui.anyCtxMenuIsOpen() or ctx.menu_bar_focused) .off else .on;
    _ = try ui.pushTag("floating");
    _ = try ui.push(.focus_hot, focus);
    _ = try ui.push(.focus_active, focus);
    defer {
        _ = ui.pop(.focus_active);
        _ = ui.pop(.focus_hot);
        _ = ui.popTag();
    }
    const container = try widgets.floatingContainer(ui, rect, open_t, "###floating_view_container_tab_settings");
    var pressed_outside = false;
    var it: ?*core.EventNode = null;
    while (ui.nextEvent(it)) |e| {
        it = e;
        if (e.v.kind == .press and e.v.key == .left_mouse_button and !container.rect.contains(e.v.pos)) pressed_outside = true;
    }
    {
        _ = try ui.push(.parent, container);
        defer _ = ui.pop(.parent);
        _ = try ui.push(.pref_width, .pct(1, 0));
        defer _ = ui.pop(.pref_width);
        _ = try ui.spacer(.px(pad, 1));
        try title(ui, ctx, tab, row_h);
        _ = try ui.setNext(.pref_height, .px(rows_h, 1));
        _ = try ui.setNext(.child_layout_axis, .y);
        const rows = try ui.buildBoxFromString(flag.clip, "###tab_settings_rows");
        _ = try ui.push(.parent, rows);
        defer _ = ui.pop(.parent);
        const min: core.PointF32 = .{ .x = rect.min.x, .y = rect.min.y + pad + row_h };
        try settings.build(.{
            .ui = ui,
            .rect = .{ .min = min, .max = .{ .x = rect.max.x, .y = min.y + rows_h } },
            .tab = tab,
            .states = ctx.states,
            .user = ctx.user,
        });
    }
    _ = ui.signalFromBox(container);

    // the rest of the content darkened
    _ = try ui.pushTag("inactive");
    _ = try ui.push(.transparency, 1 - open_t);
    _ = try ui.pushRect(content);
    _ = try ui.buildBoxFromKey(flag.draw_background | flag.floating, .zero);
    _ = ui.popRect();
    _ = ui.pop(.transparency);
    _ = ui.popTag();

    if (pressed_outside or ui.slotPress(.cancel)) self.open = false;
    self.closed_by_press = !self.open and pressed_outside;
}

pub fn close(self: *TabSettings) void {
    self.open = false;
}

/// The title: the tab's, weak.
fn title(ui: *State, ctx: Context, tab: *const Panel.Tab, height: f32) core.Error!void {
    const rule = View.ruleFromName(ctx.rules, tab.view) orelse return;
    const arena = ui.buildArena();
    const name = if (rule.tab_title) |f| try f(arena, tab, ctx.user) else rule.title;
    _ = try ui.setNext(.pref_height, .px(height, 1));
    _ = try ui.rowBegin();
    defer _ = ui.rowEnd();
    _ = try ui.spacer(ui.em(0.5, 1));
    _ = try ui.setNextTag("weak");
    _ = try widgets.label(ui, try arena.print("{s} Settings", .{name}));
}
