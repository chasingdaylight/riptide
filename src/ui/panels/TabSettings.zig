//! A tab's settings: a floating view in the place of the lister, of the
//! tab's font size and the rows its view's rule builds, opened by
//! `tab_settings`, which the gear button of the selected tab of the
//! focused panel queues.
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
/// The font size's field.
buf: [16]u8 = undefined,
edit: widgets.Edit = .{ .buffer = &.{} },

/// What the view did in a frame: whether a field is being edited, which
/// keeps keys that type text from running commands, and a font size typed
/// that is none.
pub const Outcome = struct { editing: bool = false, bad_font_size: bool = false };

/// Whether `tab` has settings: every view's tab has its font size, as the
/// reference's views inherit its `tab` schema, and some views more.
pub fn hasSettings(rules: []const View.Rule, tab: *const Panel.Tab) bool {
    return View.ruleFromName(rules, tab.view) != null;
}

/// The rows of `tab`'s view's own settings, after the font size's.
fn viewSettings(rules: []const View.Rule, tab: *const Panel.Tab) ?View.Settings {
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
    if (!hasSettings(rules, tab)) return;
    self.* = .{ .open = true, .tab = tab.id, .opener = regs.ui_key, .reset_open = true };
}

/// What the view's rows are given besides the tab.
pub const Context = struct {
    tree: *Tree,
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
pub fn build(self: *TabSettings, ui: *State, ctx: Context, content: Bounds, window: Bounds) core.Error!Outcome {
    if (!self.open) {
        self.closed_by_press = false;
        return .{};
    }
    const tab = ctx.tree.tabFromId(self.tab) orelse {
        self.close();
        return .{};
    };
    if (!hasSettings(ctx.rules, tab)) {
        self.close();
        return .{};
    }
    const own = viewSettings(ctx.rules, tab);
    var out: Outcome = .{};
    const fs = ui.top(.font_size);
    const row_h = @floor(fs * View.settings_row_ems);
    const rows_h = row_h * @as(f32, @floatFromInt(1 + if (own) |o| o.rows else 0));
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
        _ = try ui.setNext(.focus_hot, .on);
        _ = try ui.setNext(.focus_active, .on);
        const rows = try ui.buildBoxFromString(flag.clip | flag.default_focus_nav_y, "###tab_settings_rows");
        _ = try ui.push(.parent, rows);
        defer _ = ui.pop(.parent);
        _ = try ui.push(.pref_height, .px(row_h, 1));
        defer _ = ui.pop(.pref_height);
        out = try self.fontSizeRow(ui, ctx.tree, tab);
        if (own) |o| {
            const min: core.PointF32 = .{ .x = rect.min.x, .y = rect.min.y + pad + row_h * 2 };
            try o.build(.{
                .ui = ui,
                .rect = .{ .min = min, .max = .{ .x = rect.max.x, .y = rect.min.y + pad + row_h + rows_h } },
                .tab = tab,
                .tree = ctx.tree,
                .states = ctx.states,
                .user = ctx.user,
            });
        }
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
    return out;
}

pub fn close(self: *TabSettings) void {
    self.open = false;
}

/// The row of the tab's font size, "Tab Font Size" (the reference's `tab`
/// schema's `font_size`), the window's while the tab has none.
fn fontSizeRow(self: *TabSettings, ui: *State, tree: *Tree, tab: *Panel.Tab) core.Error!Outcome {
    var out: Outcome = .{};
    self.edit.buffer = &self.buf;
    try rowBegin(ui, "Tab Font Size");
    defer _ = ui.rowEnd();
    const size = View.fontSize(tab) orelse ui.top(.font_size);
    _ = try ui.setNext(.pref_width, .pct(1, 0));
    const sig = try widgets.lineEdit(ui, &self.edit, try ui.buildArena().print("{d}", .{size}), "###tab_font_size");
    if (sig.committed()) {
        const typed = std.mem.trim(u8, self.edit.text(), " \t");
        if (std.fmt.parseInt(u32, typed, 10)) |n| {
            try View.setFontSize(tree, tab, @floatFromInt(@min(n, View.max_font_size)));
        } else |_| out.bad_font_size = true;
    }
    out.editing = sig.box.has(flag.clip);
    return out;
}

/// A row of the view, with the setting's name left of its value.
pub fn rowBegin(ui: *State, name: []const u8) core.Error!void {
    _ = try ui.setNext(.pref_width, .pct(1, 0));
    _ = try ui.rowBegin();
    _ = try ui.spacer(ui.em(0.5, 1));
    _ = try ui.setNext(.pref_width, ui.em(14, 1));
    _ = try ui.setNextTag("weak");
    _ = try widgets.label(ui, name);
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
