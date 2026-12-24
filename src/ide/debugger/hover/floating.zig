//! The value hover's table: the expression the mouse rests on as a watch
//! table's row, expanded, floating below it once the mouse has rested
//! long enough; pressed, it takes the keyboard and stays until a press
//! outside it or Escape. Built first in the frame, as the reference builds
//! its floating views. Ported from the hover evaluation of
//! `rd_window_frame` ("try to add hover eval", the floating view's
//! container and "hover eval focus rules"; `src/raddbg/raddbg_core.c`),
//! commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games
//! Tools; its open animation's squish only, and as wide as its rows need
//! (`fit.zig`) where the reference's is 70 ems. An expression that is a
//! view (`bitmap(...)`, `color(...)`) shows as the view, 70 ems by 40.

const std = @import("std");
const eval = @import("../../../debug/eval/__root__.zig");
const ui = @import("../../../ui/__root__.zig");
const Frame = @import("../../Frame.zig");
const Hover = @import("Hover.zig");
const fit = @import("fit.zig");
const follow = @import("follow.zig");
const table = @import("../watch/table.zig");
const views = @import("../watch/views.zig");
const viz_views = @import("../viz_views/__root__.zig");

const core = ui.core;
const flag = core.box_flag;
const Bounds = core.Bounds;
const Context = ui.panels.View.Context;
const Tab = ui.panels.Tab;

/// The most rows the table shows before it scrolls.
const max_rows = 12;

/// Builds the table while the hover is open, within `window`.
pub fn build(fr: *Frame, s: *core.State, window: Bounds) core.Error!void {
    const tables = &fr.debugger.tables;
    const h = &tables.hover;
    const now = s.input.now_us;
    h.nextFrame();
    h.shown = false;
    if (h.waiting(now)) s.is_animating = true;
    const popup = s.anyCtxMenuIsOpen() or fr.lister.open or fr.panel_frame.tab_settings.open;
    if (!h.isOpen(now, popup) or fr.debugger.stack.selectedRow() == null) {
        h.focused = false;
        return;
    }
    const a = s.buildArena();
    const c = try tables.evaluator.scope(s.build_index, views.inputOf(fr));
    if (tables.evaluator.pending) s.is_animating = true;
    // through a debug adapter, its value of the expression
    const query = if (fr.debugger.dap.session == null) h.string.items else try follow.dapQuery(fr, a, h.string.items) orelse {
        h.focused = false;
        return;
    };
    const e = try eval.bundles.evalFromString(c, query);
    if (e.msgs.max_kind != .null) {
        h.focused = false;
        return;
    }
    if (h.changed) {
        h.changed = false;
        tables.resetView(Hover.tab_id);
        (try h.states.get(table.TabState, Hover.tab_id)).* = .{};
        h.view_slot = .{};
    }

    // its size: its rows, up to a dozen, as wide as they need up to 70 ems,
    // inside the window across
    const v = try tables.view(Hover.tab_id);
    const opts: table.Options = .{ .query = query, .rules = &tables.evaluator.rules, .rich_hover = &fr.debugger.rich_hover, .explicit_root = true };
    const fs = s.top(.font_size);
    const tree = try table.treeOf(c, a, v, opts);
    const rows = @min(max_rows, tree.count);
    // a view at the top: the reference's catchall size
    const rule = try eval.viz.type_info.ruleFromTypeKey(c, &tables.evaluator.rules, e.irtree.type_key);
    const top_view = viz_views.kindOf(rule.string);
    const fitted: fit.Fit = if (top_view != null) .{ .width = @floor(70 * fs) } else try fit.of(c, s, a, v, opts, &tree, @floor(70 * fs));
    const height = if (top_view != null) @floor(40 * fs) else @as(f32, @floatFromInt(rows)) * @floor(fs * 2.2);
    var rect: Bounds = .{ .min = h.spawn, .max = .{ .x = h.spawn.x + fitted.width, .y = h.spawn.y + height } };
    const inside = ui.widgets.insideWindow(rect, window);
    rect.min.x = inside.min.x;
    rect.max.x = inside.max.x;

    const open_t = try s.animate(.fromString(.zero, "value_hover_open"), 1, .{});
    _ = try s.pushTag("floating");
    defer _ = s.popTag();
    try s.setNextRect(rect);
    _ = try s.setNext(.child_layout_axis, .y);
    _ = try s.setNext(.squish, 0.1 - 0.1 * open_t);
    _ = try s.setNext(.transparency, 1 - open_t);
    try s.pushCornerRadius(fs * 0.15);
    const box = try s.buildBoxFromString(flag.clickable | flag.draw_border | flag.draw_background | flag.draw_background_blur |
        flag.round_children_by_parent | flag.draw_drop_shadow | flag.squish_anchored, "###value_hover");
    s.popCornerRadius();

    // presses inside and outside it
    var pressed = false;
    var outside = false;
    var it: ?*core.EventNode = null;
    while (s.nextEvent(it)) |n| {
        it = n;
        if (n.v.kind != .press or n.v.key != .left_mouse_button) continue;
        if (rect.contains(n.v.pos)) pressed = true else outside = true;
    }

    // the table, clipped to the box, with the keyboard once pressed
    const out = blk: {
        _ = try s.push(.parent, box);
        defer _ = s.pop(.parent);
        _ = try s.setNext(.pref_width, .pct(1, 0));
        _ = try s.setNext(.pref_height, .px(rect.size().y, 1));
        _ = try s.setNext(.child_layout_axis, .y);
        const contents = try s.buildBoxFromString(flag.clip, "###view_contents_container");
        _ = try s.push(.parent, contents);
        defer _ = s.pop(.parent);
        if (top_view) |kind| {
            const text = try viz_views.build(s, c, kind, e, rect.size(), &h.view_slot);
            break :blk table.Outcome{ .committed = if (text) |t| .{ .value = e, .text = t } else null };
        }
        const focus: core.FocusKind = if (h.focused) .on else .off;
        _ = try s.push(.focus_hot, focus);
        defer _ = s.pop(.focus_hot);
        _ = try s.push(.focus_active, focus);
        defer _ = s.pop(.focus_active);
        const tab: Tab = .{ .id = Hover.tab_id, .panel = fr.tree.focused, .view = views.watch_name, .settings = fitted.settings };
        const ctx: Context = .{ .ui = s, .rect = rect, .tab = &tab, .tree = fr.tree, .states = &h.states, .user = fr };
        break :blk try table.build(ctx, c, v, opts);
    };
    if (out.text_input and h.focused) fr.text_edit_mode = true;
    try views.take(fr, c, a, out);
    views.askWanted(fr, s);

    // `hover eval focus rules`
    if (pressed or out.pressed) h.focused = true;
    if (s.signalFromBox(box).mouseOver() or h.focused) {
        h.keep(now);
    } else fr.redrawIn((h.last_us + Hover.open_delay_us) -| now + 1);
    if (outside or s.slotPress(.cancel)) {
        h.clear();
        return;
    }
    h.shown = true;
}
