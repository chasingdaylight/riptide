//! A panel's tab bar: its tabs, each with a close button, and a button
//! that opens a new tab. A tab is pressed to select it, middle-clicked to
//! close it, right-clicked for its menu, and dragged to move it; a tab
//! dropped on the panel goes to the bar, at the tab boundary nearest the
//! mouse. The selected tab of the focused panel also has a button that
//! opens its settings, if its view has some.
//!
//! After the tab parts of the "panel leaf UI" part of `rd_window_frame`
//! ("compute tab build tasks", "build tab bar container", "determine tab
//! drop site", "build tab bar contents", "accept tab drops";
//! `src/raddbg/raddbg_core.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. Its gear
//! button is on every view's tabs.

const std = @import("std");
const cmds = @import("../commands/__root__.zig");
const core = @import("../core/__root__.zig");
const draw = @import("rstd").rgl.drawlist;
const icons = @import("../icons/__root__.zig");
const leaf = @import("leaf.zig");
const menus = @import("menus.zig");
const Frame = @import("Frame.zig");
const Panel = @import("Panel.zig");
const TabSettings = @import("TabSettings.zig");
const View = @import("View.zig");

const Allocator = std.mem.Allocator;
const Key = core.Key;
const State = core.State;
const Tab = Panel.Tab;
const flag = core.box_flag;

/// A tab to build, with its title and its view's icon, and its width this
/// frame and the width it grows to (`TabTask`).
const TabTask = struct { tab: *Tab, title: []const u8, icon: ?icons.Kind, width: f32, target: f32 };

/// Builds `panel`'s tab bar in `r.tab_bar`.
pub fn build(frame: *Frame, ui: *State, panel: *Panel, r: leaf.Rects, catchall: Key, changing: bool) core.Error!void {
    const fs = ui.top(.font_size);
    const close_width = fs * 2.5;
    const tasks = try tabTasks(frame, ui, panel, changing, close_width);

    try ui.pushCornerRadius(0);
    _ = try ui.pushRect(r.tab_bar);
    const bar = try ui.buildBoxFromPrint(flag.clip | flag.allow_overflow_y | flag.view_clamp_x | flag.view_scroll_x | flag.clickable, "tab_bar_{d}", .{panel.id});
    _ = ui.popRect();
    ui.popCornerRadius();
    const off_y: f32 = if (panel.tab_side == .max) r.tab_bar_height - r.tab_height else 0;
    bar.view_off.y = off_y;
    bar.view_off_target.y = off_y;
    const drop_prev = dropPrev(ui, bar.rect, tasks);
    const drop_active = frame.drag.isActive() and ui.dropHotKey().eql(catchall) and !isNoOp(frame, panel, tasks, drop_prev);

    _ = try ui.push(.focus_hot, .off);
    _ = try ui.push(.focus_active, .off);
    _ = try ui.push(.parent, bar);
    _ = try ui.push(.pref_height, .pct(1, 0));
    _ = try ui.pushTag("tab");
    defer {
        _ = ui.popTag();
        _ = ui.pop(.pref_height);
        _ = ui.pop(.parent);
        _ = ui.pop(.focus_active);
        _ = ui.pop(.focus_hot);
    }
    _ = try ui.spacer(ui.em(0.5, 1));
    {
        const radius = fs * 0.6;
        const top = panel.tab_side == .min;
        _ = try ui.push(.corner_radius_00, if (top) radius else 0);
        _ = try ui.push(.corner_radius_01, if (top) 0 else radius);
        _ = try ui.push(.corner_radius_10, if (top) radius else 0);
        _ = try ui.push(.corner_radius_11, if (top) 0 else radius);
        defer {
            _ = ui.pop(.corner_radius_11);
            _ = ui.pop(.corner_radius_10);
            _ = ui.pop(.corner_radius_01);
            _ = ui.pop(.corner_radius_00);
        }
        if (drop_active and drop_prev == null) try dropSpot(ui, panel, r, catchall, changing);
        for (tasks) |t| {
            try tab(frame, ui, panel, r, t, changing, close_width);
            if (drop_active and drop_prev == t.tab) try dropSpot(ui, panel, r, catchall, changing);
        }
    }
    try addButton(frame, ui, panel, r, changing);
    _ = try ui.spacer(ui.em(0.5, 1));
    _ = ui.signalFromBox(bar);
    // the room left of the focused panel's zoom button
    if (!frame.drag.isActive()) scrollToShown(frame.attention.tab, panel, bar, tasks, r.tab_bar.size().x - r.tab_height, fs);
    if (drop_active and frame.drag.drop()) {
        try frame.push(.move_view, .{ .view = frame.drag.tab, .dst_panel = panel.id, .panel = frame.drag.panel, .prev_tab = if (drop_prev) |p| p.id else 0 });
    }
}

/// Each tab's title and width: its title's, a close button's, a settings
/// button's if it has one, and an em, no more than 20 em, growing from
/// nothing when it is new.
fn tabTasks(frame: *Frame, ui: *State, panel: *Panel, changing: bool, close_width: f32) core.Error![]TabTask {
    const arena = ui.buildArena();
    const fs = ui.top(.font_size);
    const tasks = try arena.alloc(TabTask, panel.tabs.items.len);
    const reset = frame.resetting(changing);
    for (panel.tabs.items, tasks) |t, *task| {
        const rule = View.ruleFromName(frame.rules, t.view);
        const title = if (rule) |r|
            (if (r.tab_title) |f| try f(arena, t, frame.user) else r.title)
        else
            t.view;
        const icon = if (rule) |r| r.icon else null;
        const buttons: f32 = if (hasSettingsButton(frame, panel, t)) 2 else 1;
        const target = @min(fs * 20, try textWidth(ui, title, icon) + close_width * buttons + fs);
        const key = try core.Key.fromPrint(arena, .zero, "tab_width_{d}", .{t.id});
        const w = try ui.animate(key, target, .{ .initial = if (reset) target else 0, .rate = ui.animation_info.menu_animation_rate });
        task.* = .{ .tab = t, .title = title, .icon = icon, .width = @floor(w), .target = @floor(target) };
    }
    return tasks;
}

/// The title's width in the font on the stacks (`dr_dim_from_fstrs`).
fn textWidth(ui: *State, title: []const u8, icon: ?icons.Kind) core.Error!f32 {
    const cache = ui.font_cache orelse return 0;
    const list = (try titleFstrs(ui, title, icon)) orelse return 0;
    return (try draw.dimFromFstrs(ui.buildArena(), cache, ui.top(.tab_size), &list)).x;
}

/// A tab's title after its view's icon, in the font and color on the
/// stacks, as `rd_title_fstrs_from_cfg` gives a tab's; null without a font.
fn titleFstrs(ui: *State, title: []const u8, icon: ?icons.Kind) core.Error!?draw.FStrList {
    const f = ui.top(.font) orelse return null;
    const params: draw.FStrParams = .{ .font = f, .raster_flags = ui.top(.text_raster_flags), .color = try ui.colorFromName("text"), .size = ui.top(.font_size) };
    var list: draw.FStrList = .empty;
    if (icon) |kind| try icons.pushTitleIcon(ui, &list, kind, params, "  ");
    try list.push(ui.buildArena(), .{ .string = title, .params = params });
    return list;
}

/// A tab: a column as wide as the tab, holding the tab's box with its
/// title and close button; the tab dragged is hollow.
fn tab(frame: *Frame, ui: *State, panel: *Panel, r: leaf.Rects, t: TabTask, changing: bool, close_width: f32) core.Error!void {
    const fs = ui.top(.font_size);
    const selected = panel.selected_tab == t.tab;
    const omit_name = frame.drag.isTab(t.tab.id);
    _ = try ui.setNext(.child_layout_axis, .y);
    _ = try ui.setNext(.pref_width, .px(t.width, 1));
    const column = try ui.buildBoxFromPrint(if (changing) 0 else flag.animate_pos_x, "tab_column_{d}", .{t.tab.id});
    {
        _ = try ui.push(.parent, column);
        defer _ = ui.pop(.parent);
        _ = try ui.push(.pref_height, .px(r.tab_height, 1));
        defer _ = ui.pop(.pref_height);
        _ = try ui.pushTag(if (omit_name) "hollow" else "");
        defer _ = ui.popTag();
        _ = try ui.pushTag(if (!omit_name and !selected) "inactive" else "");
        defer _ = ui.popTag();
        _ = try ui.spacer(.px(if (panel.tab_side == .max) r.tab_bar_height - r.tab_height - 1 else 1, 1));
        const box = try ui.buildBoxFromPrint(flag.draw_hot_effects | flag.draw_background | flag.draw_border |
            (if (selected) flag.draw_drop_shadow else 0) | flag.clickable, "tab_{d}", .{t.tab.id});
        if (!omit_name) {
            _ = try ui.push(.parent, box);
            defer _ = ui.pop(.parent);
            _ = try ui.setNext(.pref_width, .pct(1, 0));
            _ = try ui.rowBegin();
            _ = try ui.spacer(ui.em(0.5, 1));
            _ = try ui.setNext(.pref_width, .textDim(10, 0));
            const name = try ui.buildBoxFromKey(flag.draw_text, .zero);
            if (try titleFstrs(ui, t.title, t.icon)) |list| {
                try ui.equipDisplayFstrs(name, &list);
            } else try ui.equipDisplayString(name, t.title);
            _ = ui.rowEnd();
            if (hasSettingsButton(frame, panel, t.tab)) {
                const sig = try tabButton(ui, r, try ui.buildArena().print("{s}###edit_view_{d}", .{ icons.text(.gear), t.tab.id }), close_width, fs);
                if (sig.pressed()) try frame.push(.tab_settings, .{ .panel = panel.id, .tab = t.tab.id, .ui_key = sig.box.key });
            }
            const close = try tabButton(ui, r, try ui.buildArena().print("{s}###close_view_{d}", .{ icons.text(.x), t.tab.id }), close_width, fs);
            if (close.clicked() or close.middleClicked()) try frame.push(.close_tab, .{ .tab = t.tab.id });
            try frame.attention.draw(ui, t.tab.id, .{ .x = t.width, .y = r.tab_height });
        }
        const sig = ui.signalFromBox(box);
        if (sig.pressed()) {
            try frame.push(.focus_tab, .{ .panel = panel.id, .tab = t.tab.id });
            try frame.push(.focus_panel, .{ .panel = panel.id });
        } else if (sig.dragging() and !frame.drag.isActive() and ui.dragDelta().length() > 10) {
            frame.drag.begin(panel.id, t.tab.id);
        } else if (sig.rightClicked()) {
            try frame.push(.focus_tab, .{ .panel = panel.id, .tab = t.tab.id });
            try frame.push(.focus_panel, .{ .panel = panel.id });
            menus.openTabMenu(ui, box);
        } else if (sig.middleClicked()) {
            try frame.push(.close_tab, .{ .tab = t.tab.id });
        }
    }
    _ = try ui.spacer(.px(@floor(fs * 0.4), 1));
}

/// Scrolls the bar so that a tab newly selected, or newly pulsing (`calling`),
/// is in view while it grows, and the one shown when the bar gets narrower
/// (#749), and leaves it where the user scrolled it otherwise (#518; the
/// reference's bar does not); `view` is the bar's width.
fn scrollToShown(calling: Panel.Id, panel: *Panel, bar: *core.Box, tasks: []const TabTask, view: f32, fs: f32) void {
    const sel = for (panel.tabs.items) |t| {
        if (t.id == calling) break t;
    } else panel.selected_tab orelse return;
    if (panel.bar_tab != sel.id or view < panel.bar_width) panel.bar_follow = true;
    panel.bar_tab = sel.id;
    panel.bar_width = view;
    if (!panel.bar_follow) return;
    // the spacers of `build` and `tab`
    var x = fs * 0.5;
    for (tasks) |t| {
        if (t.tab != sel) {
            x += t.width + @floor(fs * 0.4);
            continue;
        }
        const pad = fs * 0.5;
        var off = bar.view_off_target.x;
        if (x + t.target + pad - off > view) off = x + t.target + pad - view;
        if (x - pad < off) off = x - pad;
        bar.view_off_target.x = @max(0, off);
        panel.bar_follow = t.width < t.target;
        return;
    }
    panel.bar_follow = false;
}

/// The tab after which a tab dropped on the bar goes, none for the first
/// place: the one whose end, on the bar's lower edge, is nearest the mouse.
fn dropPrev(ui: *const State, bar: core.Bounds, tasks: []const TabTask) ?*Tab {
    var best: f32 = 1000000;
    var prev: ?*Tab = null;
    var off: f32 = 0;
    for (0..tasks.len + 1) |i| {
        if (i > 0) off += tasks[i - 1].width;
        const anchor: core.PointF32 = .{ .x = bar.min.x + off, .y = bar.max.y };
        const d = ui.mouse.sub(anchor).length();
        if (d < best) {
            best = d;
            prev = if (i > 0) tasks[i - 1].tab else null;
        }
    }
    return prev;
}

/// Whether dropping after `prev` leaves the tab dragged where it is
/// ("turn off drop visualization if this drag would be a no-op").
fn isNoOp(frame: *const Frame, panel: *const Panel, tasks: []const TabTask, prev: ?*Tab) bool {
    if (frame.drag.panel != panel.id) return false;
    if (prev) |p| if (p.id == frame.drag.tab) return true;
    for (tasks, 0..) |t, i| {
        const before: ?*Tab = if (i == 0) null else tasks[i - 1].tab;
        if (before == prev and t.tab.id == frame.drag.tab) return true;
    }
    return false;
}

/// The hollow space where the tab dragged would go, lit with the panel's
/// catch-all site.
fn dropSpot(ui: *State, panel: *const Panel, r: leaf.Rects, catchall: Key, changing: bool) core.Error!void {
    const fs = ui.top(.font_size);
    _ = try ui.setNext(.child_layout_axis, .y);
    _ = try ui.setNext(.pref_width, .px(fs * 4, 1));
    const column = try ui.buildBoxFromKey(if (changing) 0 else flag.animate_pos_x, .zero);
    {
        _ = try ui.push(.parent, column);
        defer _ = ui.pop(.parent);
        _ = try ui.push(.pref_height, .px(r.tab_height, 1));
        defer _ = ui.pop(.pref_height);
        _ = try ui.pushTag("hollow");
        defer _ = ui.popTag();
        _ = try ui.spacer(.px(if (panel.tab_side == .max) r.tab_bar_height - r.tab_height - 1 else 1, 1));
        _ = try ui.setNext(.group_key, catchall);
        _ = try ui.buildBoxFromKey(flag.draw_hot_effects | flag.draw_background | flag.draw_border | flag.clickable, .zero);
    }
    _ = try ui.spacer(.px(@floor(fs * 0.4), 1));
}

/// Whether `t` has a settings button: the selected tab of the focused
/// panel, of a view with settings (every view has the tab's font size).
fn hasSettingsButton(frame: *const Frame, panel: *const Panel, t: *const Tab) bool {
    return panel.selected_tab == t and frame.tree.focused == panel and TabSettings.hasSettings(frame.rules, t);
}

/// A tab's close or settings button, `string` its icon and key.
fn tabButton(ui: *State, r: leaf.Rects, string: []const u8, close_width: f32, fs: f32) core.Error!core.Signal {
    _ = try ui.push(.pref_width, .px(close_width, 1));
    _ = try ui.push(.text_alignment, .center);
    _ = try ui.push(.font_size, fs * 0.75);
    try icons.pushFont(ui);
    try pushTags(ui, &.{ ".", "tab", "weak", "implicit" });
    _ = try ui.push(.visual_margin_x, @ceil(fs * 0.5));
    _ = try ui.push(.visual_margin_y, @floor(r.tab_height - close_width + fs * 0.25));
    try ui.pushCornerRadius(fs);
    defer {
        ui.popCornerRadius();
        _ = ui.pop(.visual_margin_y);
        _ = ui.pop(.visual_margin_x);
        popTags(ui, 4);
        icons.popFont(ui);
        _ = ui.pop(.font_size);
        _ = ui.pop(.text_alignment);
        _ = ui.pop(.pref_width);
    }
    const box = try ui.buildBoxFromString(flag.clickable | flag.draw_border | flag.draw_background | flag.draw_text |
        flag.draw_hot_effects | flag.draw_active_effects, string);
    return ui.signalFromBox(box);
}

/// The button after the tabs that opens a new tab, from a menu of views.
fn addButton(frame: *Frame, ui: *State, panel: *Panel, r: leaf.Rects, changing: bool) core.Error!void {
    const vh = r.tab_height;
    _ = try ui.push(.text_alignment, .center);
    _ = try ui.push(.pref_width, .px(vh, 1));
    _ = try ui.push(.pref_height, .px(vh, 1));
    _ = try ui.pushTag(".");
    defer {
        _ = ui.popTag();
        _ = ui.pop(.pref_height);
        _ = ui.pop(.pref_width);
        _ = ui.pop(.text_alignment);
    }
    _ = try ui.setNext(.child_layout_axis, .y);
    const container = try ui.buildBoxFromString(if (changing) 0 else flag.animate_pos_x, "###add_new_tab");
    _ = try ui.push(.parent, container);
    defer _ = ui.pop(.parent);
    _ = try ui.spacer(.px(if (panel.tab_side == .max) r.tab_bar_height - vh - 1 else 1, 1));
    try ui.pushCornerRadius((vh - vh / 4) / 3);
    _ = try ui.push(.visual_margin_x, vh / 5);
    _ = try ui.push(.visual_margin_y, vh / 5);
    try pushTags(ui, &.{ "implicit", "weak" });
    try icons.pushFont(ui);
    const box = try ui.buildBoxFromPrint(flag.draw_text | flag.draw_border | flag.draw_background | flag.draw_hot_effects |
        flag.draw_active_effects | flag.clickable | flag.disable_text_trunc, "{s}##add_new_tab_button_{d}", .{ icons.text(.add), panel.id });
    icons.popFont(ui);
    popTags(ui, 2);
    _ = ui.pop(.visual_margin_y);
    _ = ui.pop(.visual_margin_x);
    ui.popCornerRadius();
    const sig = ui.signalFromBox(box);
    if (sig.pressed()) {
        try frame.push(.focus_panel, .{ .panel = panel.id });
        try frame.queue.push(cmds.run_command.name, .{ .cmd_name = cmds.Lister.open_tab, .panel = panel.id, .ui_key = box.key });
    }
    if (sig.hovering() and !ui.anyCtxMenuIsOpen()) {
        try ui.tooltipBegin();
        ui.tooltip_anchor_key = box.key;
        _ = try ui.setNext(.pref_width, .childrenSum(1));
        _ = try ui.rowBegin();
        _ = try ui.setNext(.pref_width, .textDim(10, 1));
        _ = try ui.buildBoxFromString(flag.draw_text, "Open New Tab");
        if (frame.bindings) |ctx| try cmds.binding_buttons.bindingButtons(ui, ctx, cmds.Lister.open_tab, "", 1, .{ .no_edit = true });
        _ = ui.rowEnd();
        try ui.tooltipEnd();
    }
}

fn pushTags(ui: *State, list: []const []const u8) Allocator.Error!void {
    for (list) |t| _ = try ui.pushTag(t);
}

fn popTags(ui: *State, n: usize) void {
    for (0..n) |_| _ = ui.popTag();
}
