//! The properties view: the properties of the form last focused in a
//! designer view (`src/designer/properties.zig`), its primary control's
//! or, with none selected, the form's own, a row each as the RAD
//! Debugger's settings rows: a name, and a line edit, a toggle switch or a
//! choice. A line edit is edited after a double click or Return, and
//! Return sets the property; what keeps it from being set goes to the
//! status bar. Below the form's own, the menu editor: a row an item, the
//! buttons that change the menu, and the selected item's fields.

const std = @import("std");
const ui = @import("../ui/__root__.zig");
const kinds = @import("../form/kinds.zig");
const menu_properties = @import("../designer/menu_properties.zig");
const properties = @import("../designer/properties.zig");
const text_view = @import("text_view.zig");
const Design = @import("../designer/Design.zig");
const Frame = @import("Frame.zig");

const core = ui.core;
const flag = core.box_flag;
const widgets = ui.widgets;
const Context = ui.panels.View.Context;
const Field = properties.Field;

pub const name = "properties";

pub const TabState = struct {
    scroll_pt: core.ScrollPt = .{},
    cursor: widgets.ScrollListPoint = .{ 0, 0 },
    /// The field being edited, one at a time
    buf: [256]u8 = undefined,
    edit: widgets.Edit = .{ .buffer = &.{} },
    /// A field was being edited at the last build
    editing: bool = false,
    /// The menu item selected in the menu editor
    menu_at: ?usize = null,
};

const Row = union(enum) {
    heading,
    field: Field,
    alignment,
    anchor,
    /// The first or second row of the dock's buttons
    dock: u1,
    flag: kinds.Flag,
    menu_heading,
    menu_item: usize,
    /// The first or second row of the menu editor's buttons
    menu_buttons: u1,
    menu_field: menu_properties.Field,
};

fn frameOf(ctx: Context) ?*Frame {
    const p = ctx.user orelse return null;
    return @ptrCast(@alignCast(p));
}

pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const fr = frameOf(ctx) orelse return;
    const d = fr.targetDesign() orelse return text_view.message(ctx, "No form is open in a designer view.");
    const st = try ctx.state(TabState);
    st.edit.buffer = &st.buf;
    const session = &d.session;
    const arena = s.buildArena();

    var rows: std.ArrayList(Row) = .empty;
    try rows.append(arena, .heading);
    for (std.enums.values(Field)) |f| if (properties.shown(session, f)) try rows.append(arena, .{ .field = f });
    if (properties.alignment(session) != null) try rows.append(arena, .alignment);
    if (properties.anchorSides(session) != null) try rows.append(arena, .anchor);
    if (properties.dock(session) != null) try rows.appendSlice(arena, &.{ .{ .dock = 0 }, .{ .dock = 1 } });
    for (std.enums.values(kinds.Flag)) |f| if (properties.hasFlag(session, f)) try rows.append(arena, .{ .flag = f });
    if (session.primary() == null) {
        if (st.menu_at) |at| {
            if (at >= session.form.menu.len) st.menu_at = null;
        }
        try rows.append(arena, .menu_heading);
        for (0..session.form.menu.len) |i| try rows.append(arena, .{ .menu_item = i });
        try rows.appendSlice(arena, &.{ .{ .menu_buttons = 0 }, .{ .menu_buttons = 1 } });
        for (std.enums.values(menu_properties.Field)) |f| if (menu_properties.shown(session, st.menu_at, f)) try rows.append(arena, .{ .menu_field = f });
    }

    _ = try s.push(.focus_active, .on);
    const focused = s.isFocusActive();
    _ = s.pop(.focus_active);

    // the line edits' navigating parent
    _ = try s.setNext(.focus_hot, .on);
    _ = try s.setNext(.focus_active, .on);
    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try s.setNext(.pref_height, .pct(1, 0));
    _ = try s.setNext(.child_layout_axis, .y);
    const nav = try s.buildBoxFromString(flag.default_focus_nav_y, "###properties");
    _ = try s.push(.parent, nav);
    defer _ = s.pop(.parent);

    const fs = s.top(.font_size);
    const n: i64 = @intCast(rows.items.len);
    const params: widgets.ScrollListParams = .{
        .dim_px = ctx.rect.size(),
        .row_height_px = @floor(fs * 2.4),
        .cursor_range = .{ .{}, .{} },
        .item_range = .{ .max = n },
    };
    // the scroll offset settles toward its index
    if (st.scroll_pt.settle(s.animation_info.scroll_animation_rate)) s.is_animating = true;
    const sl = try widgets.scrollListBegin(s, &params, &st.scroll_pt, &st.cursor, null);
    var pressed = false;
    var editing = false;
    var i = sl.visible_row_range.min;
    while (i < sl.visible_row_range.max) : (i += 1) {
        const out = try row(fr, s, d, st, rows.items[@intCast(i)]);
        if (out.editing) fr.text_edit_mode = fr.text_edit_mode or focused;
        editing = editing or out.editing;
        pressed = pressed or out.pressed;
    }
    sl.end(s);
    st.editing = editing;
    // a press on a row focuses the panel, as one on a view does
    if (pressed) try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
}

/// What a row's widgets did.
const Outcome = struct {
    /// A line edit is being edited
    editing: bool = false,
    pressed: bool = false,
};

fn row(fr: *Frame, s: *core.State, d: *Design, st: *TabState, r: Row) core.Error!Outcome {
    const session = &d.session;
    const arena = s.buildArena();
    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try s.rowBegin();
    defer _ = s.rowEnd();
    _ = try s.spacer(s.em(0.5, 1));
    switch (r) {
        .heading => {
            _ = try s.setNext(.pref_width, .pct(1, 0));
            _ = try widgets.label(s, try properties.heading(arena, session));
        },
        .field => |f| {
            try nameCell(s, properties.labels[@backingInt(f)]);
            _ = try s.setNext(.pref_width, .pct(1, 0));
            const value = try properties.value(arena, session, f);
            const key = try arena.print("###property_{t}", .{f});
            const sig = try widgets.lineEdit(s, &st.edit, value, key);
            if (sig.committed()) {
                const before = session.history.current().form.controls;
                if (try properties.set(arena, session, f, st.edit.text())) |why| fr.setStatus(why);
                // a tab control moved, or given its first pages, asks about the controls under it
                if (f == .x or f == .y or f == .pages) try d.askPages(before);
                d.changed();
            }
            return .{ .editing = sig.box.has(flag.clip), .pressed = sig.pressed() };
        },
        .alignment => {
            try nameCell(s, "Align");
            const now = properties.alignment(session) orelse return .{};
            var out: Outcome = .{};
            _ = try s.push(.pref_width, s.em(6, 1));
            defer _ = s.pop(.pref_width);
            for (std.enums.values(kinds.Alignment), properties.alignment_labels) |a, label| {
                if (a == now) _ = try s.setNextTag("pop");
                const sig = try widgets.button(s, try arena.print("{s}###align_{t}", .{ label, a }));
                out.pressed = out.pressed or sig.pressed();
                if (sig.clicked()) {
                    try properties.setAlignment(session, a);
                    d.changed();
                }
            }
            return out;
        },
        .anchor => {
            try nameCell(s, "Anchor");
            const sides = properties.anchorSides(session) orelse return .{};
            var out: Outcome = .{};
            _ = try s.push(.pref_width, s.em(5, 1));
            defer _ = s.pop(.pref_width);
            for (std.enums.values(properties.Side), properties.side_labels) |side, label| {
                const on = switch (side) {
                    inline else => |t| @field(sides, @tagName(t)),
                };
                if (on) _ = try s.setNextTag("pop");
                const sig = try widgets.button(s, try arena.print("{s}###anchor_{t}", .{ label, side }));
                out.pressed = out.pressed or sig.pressed();
                if (sig.clicked()) {
                    try properties.setAnchorSide(session, side, !on);
                    d.changed();
                }
            }
            return out;
        },
        .dock => |half| {
            try nameCell(s, if (half == 0) "Dock" else "");
            const now = properties.dock(session) orelse return .{};
            var out: Outcome = .{};
            _ = try s.push(.pref_width, s.em(5, 1));
            defer _ = s.pop(.pref_width);
            const first: usize = if (half == 0) 0 else 3;
            for (std.enums.values(kinds.Dock)[first..][0..3], properties.dock_labels[first..][0..3]) |to, label| {
                if (to == now) _ = try s.setNextTag("pop");
                const sig = try widgets.button(s, try arena.print("{s}###dock_{t}", .{ label, to }));
                out.pressed = out.pressed or sig.pressed();
                if (sig.clicked()) {
                    try properties.setDock(session, to);
                    d.changed();
                }
            }
            return out;
        },
        .flag => |f| {
            try nameCell(s, properties.flag_labels[@backingInt(f)]);
            const on = properties.flagOn(session, f);
            const sig = try widgets.toggleSwitch(s, on, try arena.print("###flag_{t}", .{f}));
            if (sig.pressed()) {
                try properties.setFlag(session, f, !on);
                d.changed();
            }
            return .{ .pressed = sig.pressed() };
        },
        .menu_heading => {
            _ = try s.setNext(.pref_width, .pct(1, 0));
            _ = try widgets.label(s, "Menu");
        },
        .menu_item => |i| {
            const item = &session.form.menu[i];
            _ = try s.setNext(.pref_width, .pct(1, 0));
            if (st.menu_at == i) _ = try s.setNextTag("pop");
            const sig = try widgets.button(s, try arena.print("{s}###menu_item_{d}", .{ try menu_properties.rowText(arena, item), i }));
            if (sig.clicked()) st.menu_at = i;
            return .{ .pressed = sig.pressed() };
        },
        .menu_buttons => |half| {
            var out: Outcome = .{};
            _ = try s.push(.pref_width, s.em(6, 1));
            defer _ = s.pop(.pref_width);
            const ops = std.enums.values(menu_properties.Op);
            const first: usize = if (half == 0) 0 else 4;
            for (ops[first..][0..4], menu_properties.op_labels[first..][0..4]) |op, label| {
                const sig = try widgets.button(s, try arena.print("{s}###menu_op_{t}", .{ label, op }));
                out.pressed = out.pressed or sig.pressed();
                if (sig.clicked()) {
                    const done = try menu_properties.apply(session, st.menu_at, op);
                    st.menu_at = done.index;
                    if (done.why) |why| fr.setStatus(why);
                    d.changed();
                }
            }
            return out;
        },
        .menu_field => |f| {
            const at = st.menu_at orelse return .{};
            try nameCell(s, menu_properties.labels[@backingInt(f)]);
            _ = try s.setNext(.pref_width, .pct(1, 0));
            const value = try menu_properties.value(arena, session, at, f);
            const key = try arena.print("###menu_field_{t}", .{f});
            const sig = try widgets.lineEdit(s, &st.edit, value, key);
            if (sig.committed()) {
                if (try menu_properties.set(arena, session, at, f, st.edit.text())) |why| fr.setStatus(why);
                d.changed();
            }
            return .{ .editing = sig.box.has(flag.clip), .pressed = sig.pressed() };
        },
    }
    return .{};
}

/// The property's name, left of its value.
fn nameCell(s: *core.State, string: []const u8) core.Error!void {
    _ = try s.setNext(.pref_width, s.em(9, 1));
    _ = try s.setNextTag("weak");
    _ = try widgets.label(s, string);
}

/// Whether tab `id` is a properties tab with a field being edited, whose
/// keys are the field's: undo and redo leave the form alone meanwhile.
pub fn fieldEdited(fr: *const Frame, id: ui.panels.Panel.Id) bool {
    const t = fr.tree.tabFromId(id) orelse return false;
    if (!std.mem.eql(u8, t.view, name)) return false;
    const st = fr.panel_frame.states.find(TabState, id) orelse return false;
    return st.editing;
}
