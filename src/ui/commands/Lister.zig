//! A lister: a floating view of commands, filtered by what is typed into
//! its search row, each with its bindings, and after them the program's
//! other rows (`Item`); the one clicked, or chosen with the arrows and
//! Enter, is returned to run. `open_palette` lists every command listed in
//! the interface and the items the program gives it, `open_tab` the
//! commands that open a tab; `openItems` lists items alone.
//!
//! After `RD_CmdKind_OpenPalette` and `RD_CmdKind_OpenTab` (`src/raddbg/
//! raddbg.mdesk`) and their cases in `rd_frame`, the query view's
//! rectangle and "build all floating views" in `rd_window_frame`, and the
//! search row of `rd_view_ui` (`src/raddbg/raddbg_core.c`), commit d33d0a49
//! of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. The
//! reference's watch view of the query's results is a scroll list of
//! commands here, its find icon a text glyph, and its height counts the
//! footer, which the reference's takes from the rows.

const std = @import("std");
const binding_buttons = @import("binding_buttons.zig");
const core = @import("../core/__root__.zig");
const filter = @import("filter.zig");
const lister_row = @import("lister_row.zig");
const widgets = @import("../widgets/__root__.zig");
const Availability = @import("Availability.zig");
const Item = @import("Item.zig");
const Queue = @import("Queue.zig");
const Spec = @import("Spec.zig");
const fnt = @import("rstd").rgl.font.cache;

const Bounds = core.Bounds;
const State = core.State;
const flag = core.box_flag;

const Lister = @This();

pub const open_palette = "open_palette";
pub const open_tab = "open_tab";

/// The filter tag of the commands `open_tab` lists.
pub const tab_commands = "tab_commands";

pub const specs = [_]Spec{
    .{ .name = open_palette, .display_name = "Open Palette", .description = "Opens the palette.", .search_tags = "help,cmd,lister" },
    .{ .name = open_tab, .display_name = "Open New Tab", .description = "Opens a new tab." },
};

/// The find icon, as text until there is an icon font.
const find_icon = ">";

/// What a lister reads and changes, and its fonts.
pub const Context = struct {
    bindings: binding_buttons.Context,
    /// The search row's, the descriptions' and the bindings'.
    main_font: ?fnt.Tag = null,
    /// The rest's, as the reference builds floating views in its code font.
    code_font: ?fnt.Tag = null,
    /// Which commands can run, and are on; a row of one that cannot is
    /// shown so and does not run.
    availability: ?Availability = null,
    /// The menu bar has the keyboard; the lister has it not meanwhile.
    menu_bar_focused: bool = false,
    /// The rows after the commands, for the lister's `filter_tag`.
    items: []const Item = &.{},
};

/// What was chosen: a command, and for an item its string.
pub const Choice = struct { name: []const u8, string: []const u8 = "", is_item: bool = false };

/// At most this many items are shown.
pub const max_items = 2000;

open: bool = false,
/// Empty: the commands listed in the interface.
filter_tag: []const u8 = "",
/// Whether commands are listed, or the items alone.
commands: bool = true,
/// Rows five ems tall, with descriptions; else three.
big_rows: bool = false,
/// The opening animation starts over at the next build.
reset_open: bool = false,
buffer: [256]u8 = undefined,
/// Its buffer is `buffer`, set at each build.
edit: widgets.Edit = .{ .buffer = &.{} },
scroll_pt: core.ScrollPt = .{},
/// The selected row is `cursor[1]`, from 1; 0 for none.
cursor: widgets.ScrollListPoint = .{ 0, 0 },
/// The box whose command opened the lister (`regs.ui_key`).
opener: core.Key = .zero,
/// Set in the frame a press outside closed the lister, until the next.
closed_by_press: bool = false,

/// Opens the lister for `open_palette` or `open_tab`; false for another
/// command. The press on the box that opened it, which closed it, leaves
/// it closed, as the reference cancels the query of the button pressed
/// again.
pub fn run(self: *Lister, cmd: Queue.Cmd) bool {
    const reopened = self.closed_by_press and !cmd.regs.ui_key.eql(.zero) and cmd.regs.ui_key.eql(self.opener);
    if (std.mem.eql(u8, cmd.name, open_palette)) {
        if (!reopened) self.openWith("", true, cmd.regs.ui_key);
    } else if (std.mem.eql(u8, cmd.name, open_tab)) {
        if (!reopened) self.openWith(tab_commands, false, cmd.regs.ui_key);
    } else return false;
    self.closed_by_press = false;
    return true;
}

/// Opens the lister on the commands with `filter_tag` (empty: those listed
/// in the interface), opened by the box `opener`.
pub fn openWith(self: *Lister, filter_tag: []const u8, big_rows: bool, opener: core.Key) void {
    self.* = .{ .open = true, .filter_tag = filter_tag, .big_rows = big_rows, .reset_open = true, .opener = opener };
}

/// Opens the lister on the items the program gives for `tag` alone,
/// opened by the box `opener`.
pub fn openItems(self: *Lister, tag: []const u8, opener: core.Key) void {
    self.openWith(tag, false, opener);
    self.commands = false;
}

/// What was typed.
pub fn needle(self: *const Lister) []const u8 {
    return self.buffer[0..self.edit.len];
}

/// Builds the lister if it is open, first in the frame so that it takes
/// the events first: centered in `content`, inside `window`, with the
/// rest of `content` darkened. A press outside or the cancel action
/// closes it; returns the command chosen, which closes it too.
pub fn build(self: *Lister, ui: *State, ctx: Context, content: Bounds, window: Bounds) core.Error!?Choice {
    if (!self.open) {
        self.closed_by_press = false;
        return null;
    }
    self.edit.buffer = &self.buffer;
    const arena = ui.buildArena();
    const fs = ui.top(.font_size);
    const accept = ui.slotPress(.accept);
    const listed: []const *const Spec = if (self.commands) try filter.listed(arena, ctx.bindings.specs, ctx.bindings.key_map, self.filter_tag, self.needle()) else &.{};
    const items = try filter.listedItems(arena, ctx.items, self.needle(), max_items);
    const count = listed.len + items.len;
    const n: i64 = @intCast(count);
    if (self.cursor[1] > n) self.cursor[1] = n;

    const row_h = fs * @as(f32, if (self.big_rows) 5 else 3);
    const search_h = ui.topPxHeight();
    const footer_h = fs * 4;
    const rect = insideWindow(queryRect(content, row_h * @as(f32, @floatFromInt(count)) + search_h + footer_h), window);
    const slow_rate = 1 - std.math.pow(f32, 2, -50 * ui.dt());
    const open_t = try ui.animate(.fromString(.zero, "floating_view_open_lister"), 1, .{ .rate = slow_rate, .reset = self.reset_open });
    self.reset_open = false;

    const focus: core.FocusKind = if (ui.anyCtxMenuIsOpen() or ctx.menu_bar_focused) .off else .on;
    _ = try ui.push(.font, ctx.code_font orelse ui.top(.font));
    _ = try ui.pushTag("floating");
    _ = try ui.push(.focus_hot, focus);
    _ = try ui.push(.focus_active, focus);
    defer {
        _ = ui.pop(.focus_active);
        _ = ui.pop(.focus_hot);
        _ = ui.popTag();
        _ = ui.pop(.font);
    }

    // the container
    _ = try ui.pushRect(rect);
    _ = try ui.push(.child_layout_axis, .y);
    _ = try ui.push(.squish, 0.1 - 0.1 * open_t);
    _ = try ui.push(.transparency, 1 - open_t);
    try ui.pushCornerRadius(fs);
    const container = try ui.buildBoxFromString(flag.clickable | flag.draw_border | flag.draw_background | flag.draw_background_blur |
        flag.round_children_by_parent | flag.disable_focus_overlay | flag.draw_drop_shadow, "###floating_view_container_lister");
    ui.popCornerRadius();
    _ = ui.pop(.transparency);
    _ = ui.pop(.squish);
    _ = ui.pop(.child_layout_axis);
    _ = ui.popRect();

    var pressed_outside = false;
    var it: ?*core.EventNode = null;
    while (ui.nextEvent(it)) |e| {
        it = e;
        if (e.v.kind == .press and e.v.key == .left_mouse_button and !container.rect.contains(e.v.pos)) pressed_outside = true;
    }

    var chosen: ?Choice = null;
    {
        _ = try ui.push(.parent, container);
        defer _ = ui.pop(.parent);
        _ = try ui.setNext(.pref_width, .pct(1, 0));
        _ = try ui.setNext(.pref_height, .px(rect.size().y - footer_h, 1));
        _ = try ui.setNext(.child_layout_axis, .y);
        const contents = try ui.buildBoxFromString(flag.clip, "###view_contents_container");
        _ = try ui.push(.parent, contents);
        _ = try ui.push(.pref_width, .pct(1, 0));
        try self.searchRow(ui, ctx, search_h);
        const list_h = rect.size().y - footer_h - search_h;
        chosen = try self.rows(ui, ctx, listed, items, row_h, .{ .x = rect.size().x, .y = @max(0, list_h) });
        _ = ui.pop(.pref_width);
        _ = ui.pop(.parent);
        try footer(ui, ctx);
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

    if (accept and chosen == null and count != 0) {
        const sel = self.cursor[1];
        chosen = choiceAt(listed, items, if (1 <= sel and sel <= n) @intCast(sel - 1) else 0);
    }
    if (chosen) |c| if (!c.is_item and !Availability.of(ctx.availability, c.name).enabled) {
        chosen = null;
    };
    if (chosen != null or pressed_outside or ui.slotPress(.cancel)) self.open = false;
    self.closed_by_press = !self.open and pressed_outside;
    return chosen;
}

/// The query view's rectangle: 35% of `content`'s width, centered, its top
/// where a view 80% as tall would start, `height` tall but no taller.
fn queryRect(content: Bounds, height: f32) Bounds {
    const c = content.center();
    const dim = content.size();
    const w = @floor(dim.x * 0.35);
    const max_h = dim.y * 0.8;
    const h = @min(height, max_h);
    return .{
        .min = .{ .x = c.x - w / 2, .y = c.y - max_h / 2 },
        .max = .{ .x = c.x + w / 2, .y = c.y - max_h / 2 + h },
    };
}

/// `rect` moved inside `window` on each axis.
fn insideWindow(rect: Bounds, window: Bounds) Bounds {
    var r = rect;
    inline for (.{ "x", "y" }) |a| {
        const max_delta = @field(r.max, a) - @field(window.max, a);
        const min_delta = @field(window.min, a) - @field(r.min, a);
        const delta = @max(min_delta, 0) - @max(max_delta, 0);
        @field(r.min, a) += delta;
        @field(r.max, a) += delta;
    }
    return r;
}

/// The search row: the find icon and the line edit, which has the focus.
fn searchRow(self: *Lister, ui: *State, ctx: Context, height: f32) core.Error!void {
    _ = try ui.setNext(.pref_height, .px(height, 1));
    const row = try ui.buildBoxFromString(flag.draw_border | flag.draw_drop_shadow, "###search");
    _ = try ui.push(.parent, row);
    _ = try ui.push(.pref_height, .pct(1, 0));
    _ = try ui.push(.font, ctx.main_font orelse ui.top(.font));
    _ = try ui.push(.flags, flag.disable_focus_overlay | flag.disable_focus_border);
    defer {
        _ = ui.pop(.flags);
        _ = ui.pop(.font);
        _ = ui.pop(.pref_height);
        _ = ui.pop(.parent);
    }
    {
        _ = try ui.pushTag("weak");
        defer _ = ui.popTag();
        _ = try ui.spacer(ui.em(0.5, 1));
        _ = try ui.setNext(.text_alignment, .center);
        _ = try ui.setNext(.pref_width, ui.em(2, 1));
        _ = try widgets.label(ui, find_icon);
    }
    // the line edit has the active focus, as the reference's search cell
    const edit_string = "###search_edit";
    const key: core.Key = .fromString(ui.activeSeedKey(), edit_string);
    row.default_nav_focus_active_key = key;
    row.default_nav_focus_next_active_key = key;
    _ = try widgets.lineEdit(ui, &self.edit, "", edit_string);
}

/// The row `i` of the commands `listed` and then the `items`.
fn choiceAt(listed: []const *const Spec, items: []const *const Item, i: usize) Choice {
    if (i < listed.len) return .{ .name = listed[i].name };
    const it = items[i - listed.len];
    return .{ .name = it.command, .string = it.string, .is_item = true };
}

/// The rows of `listed` and `items` in view, in a scroll list the arrows
/// move a selection in; what the row clicked runs.
fn rows(self: *Lister, ui: *State, ctx: Context, listed: []const *const Spec, items: []const *const Item, row_h: f32, dim: core.PointF32) core.Error!?Choice {
    const n: i64 = @intCast(listed.len + items.len);
    const params: widgets.ScrollListParams = .{
        .flags = .{ .nav = true, .snap = true },
        .dim_px = dim,
        .row_height_px = row_h,
        .cursor_range = .{ .{}, .{ .max = n } },
        .item_range = .{ .max = n },
        .cursor_min_is_empty_selection = .{ false, true },
    };
    const sl = try widgets.scrollListBegin(ui, &params, &self.scroll_pt, &self.cursor, null);
    var chosen: ?Choice = null;
    var i = sl.visible_row_range.min;
    while (i < sl.visible_row_range.max) : (i += 1) {
        const index: usize = @intCast(i);
        const selected = self.cursor[1] == i + 1;
        if (index >= listed.len) {
            const item = items[index - listed.len];
            if (try lister_row.itemRow(ui, item, self.needle(), selected)) chosen = choiceAt(listed, items, index);
            continue;
        }
        const spec = listed[index];
        const row_ctx: lister_row.Context = .{ .bindings = ctx.bindings, .main_font = ctx.main_font, .status = Availability.of(ctx.availability, spec.name) };
        if (try lister_row.row(ui, row_ctx, spec, self.needle(), selected, row_h)) chosen = .{ .name = spec.name };
    }
    sl.end(ui);
    return chosen;
}

/// The footer: the bindings that move, use and cancel.
fn footer(ui: *State, ctx: Context) core.Error!void {
    _ = try ui.push(.pref_width, .pct(1, 0));
    _ = try ui.push(.pref_height, .pct(1, 0));
    _ = try ui.push(.focus_hot, .off);
    _ = try ui.push(.focus_active, .off);
    defer {
        _ = ui.pop(.focus_active);
        _ = ui.pop(.focus_hot);
        _ = ui.pop(.pref_height);
        _ = ui.pop(.pref_width);
    }
    _ = try ui.setNext(.flags, flag.draw_background | flag.draw_border);
    _ = try ui.columnBegin();
    _ = try ui.spacer(ui.em(1, 1));
    _ = try ui.rowBegin();
    _ = try ui.spacer(.pct(1, 0));
    {
        _ = try ui.push(.font, ctx.main_font orelse ui.top(.font));
        _ = try ui.push(.font_size, ui.top(.font_size) * 0.8);
        _ = try ui.pushTag("alt");
        _ = try ui.push(.pref_width, .textDim(1, 1));
        _ = try ui.push(.text_alignment, .center);
        defer {
            _ = ui.pop(.text_alignment);
            _ = ui.pop(.pref_width);
            _ = ui.popTag();
            _ = ui.pop(.font_size);
            _ = ui.pop(.font);
        }
        const show: binding_buttons.Flags = .{ .no_edit = true };
        try binding_buttons.bindingButtons(ui, ctx.bindings, "move_up", "", 1, show);
        _ = try ui.spacer(ui.em(1, 1));
        _ = try widgets.label(ui, "/");
        try binding_buttons.bindingButtons(ui, ctx.bindings, "move_down", "", 1, show);
        _ = try widgets.label(ui, "to navigate");
        _ = try ui.spacer(ui.em(1, 1));
        try binding_buttons.bindingButtons(ui, ctx.bindings, "accept", "", 1, show);
        _ = try widgets.label(ui, "to use");
        _ = try ui.spacer(ui.em(1, 1));
        try binding_buttons.bindingButtons(ui, ctx.bindings, "cancel", "", 1, show);
        _ = try widgets.label(ui, "to cancel");
    }
    _ = try ui.spacer(.pct(1, 0));
    _ = ui.rowEnd();
    _ = try ui.spacer(ui.em(1, 1));
    _ = ui.columnEnd();
}
