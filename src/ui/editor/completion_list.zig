//! A completion list: a floating list of items under a place in the text,
//! what was typed highlighted in each, one selected; the up and down
//! moves (the keyboard's secondary navigation) move the selection, Return
//! and Tab choose it, a click chooses a row, and Escape or a press outside
//! cancels. The selected item's documentation floats beside it.
//!
//! After the autocompletion view of `rd_window_frame` (its rectangle under
//! its anchor, 30 ems wide and at most 30 ems tall, the floating view's
//! container, and the secondary navigation it alone takes;
//! `src/raddbg/raddbg_core.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools. The reference's rows are a watch
//! view's of a list expression; here they are a scroll list of labels,
//! and the reference's line edit, which takes the selected row as it is
//! accepted, is the editor.

const std = @import("std");
const core = @import("../core/__root__.zig");
const widgets = @import("../widgets/__root__.zig");
const rstd = @import("rstd");

const Bounds = core.Bounds;
const PointF32 = core.PointF32;
const State = core.State;
const ef = core.event_flag;
const flag = core.box_flag;
const fnt = rstd.rgl.font.cache;
const fuzzy = rstd.rgl.drawlist.fuzzy;
const perm = core.permission;

pub const Row = struct {
    label: []const u8,
    /// Shown smaller after the label: a type, a signature.
    detail: []const u8 = "",
    documentation: []const u8 = "",
};

pub const List = struct {
    scroll_pt: core.ScrollPt = .{},
    /// The selected row is `cursor[1]`, from 1.
    cursor: widgets.ScrollListPoint = .{ 0, 1 },
    reset_open: bool = true,
    /// No row is selected until one is gone to, `cursor[1]` 0 meanwhile.
    optional: bool = false,
};

pub const Outcome = union(enum) {
    none,
    /// The row chosen, from 0.
    chosen: usize,
    canceled,
};

/// Fonts for the rows and for the documentation.
pub const Fonts = struct { code: ?fnt.Tag = null, main: ?fnt.Tag = null };

/// Takes the keys that choose or cancel from the frame's events, before
/// the editor sees them: Return (typed as a new line), Tab and Escape.
pub fn keys(ui: *State, list: *const List, count: usize) Outcome {
    var it: ?*core.EventNode = null;
    while (ui.nextEvent(it)) |n| {
        it = n;
        const ev = &n.v;
        const tab = ev.kind == .navigate and ev.flags & ef.secondary != 0 and ev.flags & ef.explicit_directional == 0 and ev.delta_unit == .char and ev.delta_2s32.y > 0;
        const newline = ev.kind == .text and std.mem.eql(u8, ev.string, "\n");
        const accept = ev.kind == .press and ev.slot == .accept;
        // typed text is entered as it is where no row was gone to
        if ((newline or accept) and list.optional and list.cursor[1] == 0) return .none;
        if (tab or newline or accept) {
            if (count == 0) return .canceled;
            ui.eatEvent(n);
            return .{ .chosen = selected(list, count) };
        }
        if (ev.kind == .press and ev.slot == .cancel) {
            ui.eatEvent(n);
            return .canceled;
        }
    }
    return .none;
}

/// The selected row, from 0.
pub fn selected(list: *const List, count: usize) usize {
    const c: usize = @intCast(@max(list.cursor[1], 1));
    return @min(c, count) -| 1;
}

/// Builds the list of `rows`, with `needle` highlighted, its top left at
/// `at` and kept inside `window`; the outcome of a click on a row or a
/// press outside.
pub fn build(ui: *State, list: *List, rows: []const Row, needle: []const u8, at: PointF32, window: Bounds, fonts: Fonts) core.Error!Outcome {
    if (rows.len == 0) return .none;
    const fs = ui.top(.font_size);
    const n: i64 = @intCast(rows.len);
    const first = @intFromBool(!list.optional);
    list.cursor[1] = std.math.clamp(list.cursor[1], first, n);
    _ = try ui.push(.font, fonts.code orelse ui.top(.font));
    defer _ = ui.pop(.font);
    const row_h = ui.topPxHeight();
    const max_rows = @floor(fs * 30 / row_h);
    const shown = @min(max_rows, @as(f32, @floatFromInt(rows.len)));
    const rect = widgets.insideWindow(.{ .min = at, .max = .{ .x = at.x + @floor(30 * fs), .y = at.y + shown * row_h } }, window);
    const open_t = try ui.animate(.fromString(.zero, "completion_list_open"), 1, .{ .reset = list.reset_open });
    list.reset_open = false;

    _ = try ui.pushTag("floating");
    defer _ = ui.popTag();
    _ = try ui.push(.focus_hot, .on);
    _ = try ui.push(.focus_active, .on);
    _ = try ui.push(.permission_flags, perm.keyboard_secondary | perm.clicks | perm.scroll_x | perm.scroll_y);
    defer {
        _ = ui.pop(.permission_flags);
        _ = ui.pop(.focus_active);
        _ = ui.pop(.focus_hot);
    }
    const container = try widgets.floatingContainer(ui, rect, open_t, "###completion_list");
    var outcome: Outcome = .none;
    var it: ?*core.EventNode = null;
    while (ui.nextEvent(it)) |e| {
        it = e;
        if (e.v.kind == .press and e.v.key == .left_mouse_button and !container.rect.contains(e.v.pos)) outcome = .canceled;
    }
    {
        _ = try ui.push(.parent, container);
        defer _ = ui.pop(.parent);
        const params: widgets.ScrollListParams = .{
            .flags = .{ .nav = true, .snap = true },
            .dim_px = rect.size(),
            .row_height_px = row_h,
            .cursor_range = .{ .{}, .{ .min = first, .max = n } },
            .item_range = .{ .max = n },
            .cursor_min_is_empty_selection = .{ false, list.optional },
        };
        const sl = try widgets.scrollListBegin(ui, &params, &list.scroll_pt, &list.cursor, null);
        var i = sl.visible_row_range.min;
        while (i < sl.visible_row_range.max) : (i += 1) {
            const index: usize = @intCast(i);
            if (try row(ui, rows[index], needle, list.cursor[1] == i + 1, index)) outcome = .{ .chosen = index };
        }
        sl.end(ui);
    }
    _ = ui.signalFromBox(container);

    // the selected item's documentation, beside the list
    const sel = rows[selected(list, rows.len)];
    if (sel.documentation.len != 0) {
        _ = try ui.push(.font, fonts.main orelse ui.top(.font));
        defer _ = ui.pop(.font);
        const w = @floor(fs * 30);
        const doc_at: PointF32 = .{ .x = rect.max.x + fs * 0.5, .y = rect.min.y };
        const doc_rect = widgets.insideWindow(.{ .min = doc_at, .max = .{ .x = doc_at.x + w, .y = doc_at.y + row_h } }, window);
        _ = try ui.setNext(.fixed_x, doc_rect.min.x);
        _ = try ui.setNext(.fixed_y, doc_rect.min.y);
        try widgets.floatingTextBox(ui, open_t, w, sel.documentation, "###completion_documentation");
    }
    return outcome;
}

/// A row: the label, what was typed highlighted, and the detail after it.
fn row(ui: *State, r: Row, needle: []const u8, is_selected: bool, index: usize) core.Error!bool {
    _ = try ui.push(.focus_hot, if (is_selected) .on else .off);
    _ = try ui.push(.focus_active, .off);
    defer {
        _ = ui.pop(.focus_active);
        _ = ui.pop(.focus_hot);
    }
    _ = try ui.setNext(.child_layout_axis, .x);
    _ = try ui.setNext(.pref_width, .pct(1, 0));
    const box = try ui.buildBoxFromPrint(flag.mouse_clickable | flag.click_to_focus | flag.disable_focus_border, "###completion_row_{d}", .{index});
    _ = try ui.push(.parent, box);
    defer _ = ui.pop(.parent);
    _ = try ui.push(.focus_hot, .none);
    defer _ = ui.pop(.focus_hot);
    _ = try ui.spacer(ui.em(0.5, 1));
    _ = try ui.setNext(.pref_width, .textDim(1, 1));
    const name = try ui.buildBoxFromKey(flag.draw_text, .zero);
    try ui.equipDisplayString(name, r.label);
    if (needle.len != 0) try ui.equipFuzzyMatchRanges(name, (try fuzzy.find(ui.buildArena(), needle, r.label)).ranges);
    if (r.detail.len != 0) {
        _ = try ui.spacer(ui.em(1, 1));
        _ = try ui.pushTag("weak");
        defer _ = ui.popTag();
        _ = try ui.setNext(.pref_width, .pct(1, 0));
        _ = try ui.setNext(.text_alignment, .right);
        _ = try widgets.label(ui, r.detail);
    }
    _ = try ui.spacer(ui.em(0.5, 1));
    return ui.signalFromBox(box).clicked();
}
