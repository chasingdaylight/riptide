//! The Undo Tree view (#381, #146): the undo history of the file of the
//! text tab that last had the focus, wherever that tab is, or the
//! designer's own tree of the form of the designer tab that had it since:
//! a tree as Vim's (rstd's `text.History`, `designer/Steps.zig`), drawn as
//! `git log --graph` draws commits, a row per state, the newest first
//! (rstd's `text.history_graph`). A row shows the state's number, what its
//! step did, and whether it is where the text or the form is, or the state
//! saved; a click on a row, or Return on the selected one, goes to that
//! state (`go_to_text_state`, `go_to_design_state`). Rows as the Symbols
//! view's.

const std = @import("std");
const text_view = @import("text_view.zig");
const ui = @import("../ui/__root__.zig");
const Design = @import("../designer/Design.zig");
const Steps = @import("../designer/Steps.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const basename = std.Io.Dir.path.basename;
const core = ui.core;
const flag = core.box_flag;
const text = @import("rstd").text;
const Context = ui.panels.View.Context;
const Spec = ui.commands.Spec;

pub const name = "undo_tree";

/// The commands a row runs: the tab is the text or designer tab, the
/// string the state.
pub const specs = [_]Spec{
    .{ .name = "go_to_text_state", .display_name = "Go To Text State", .description = "Goes to a state of the text's undo history.", .list_in_ui = false },
    .{ .name = "go_to_design_state", .display_name = "Go To Design State", .description = "Goes to a state of the designer's undo history, in each of the form's files.", .list_in_ui = false },
};

/// An Undo Tree tab's scrolling and selected row.
pub const TabState = struct {
    scroll_pt: core.ScrollPt = .{},
    cursor: ui.widgets.ScrollListPoint = .{ 0, 0 },
};

/// What the view draws: a file's tree, or a form's.
const Shown = union(enum) {
    file: struct { tab: *const ui.panels.Tab, h: *const text.History, buf: *const text.Buffer },
    form: struct { tab: *const ui.panels.Tab, d: *const Design, steps: *const Steps, buffers: Steps.Buffers },
};

pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const p = ctx.user orelse return;
    const fr: *Frame = @ptrCast(@alignCast(p));
    const arena = s.buildArena();
    const shown: Shown = if (fr.undo_tree_design) blk: {
        const tab = fr.tree.tabFromId(fr.last_design_tab) orelse return text_view.message(ctx, "No designer tab has had the focus.");
        const d = fr.designOfTab(fr.last_design_tab) orelse return text_view.message(ctx, "The form is not open.");
        const link = if (d.session.link) |*l| l else return text_view.message(ctx, "The form has no files yet.");
        break :blk .{ .form = .{ .tab = tab, .d = d, .steps = &link.steps, .buffers = link.buffers } };
    } else blk: {
        const tab = fr.textTab(fr.last_text_tab) orelse return text_view.message(ctx, "No text tab has had the focus.");
        const doc = fr.documents.find(tab.expr) orelse return text_view.message(ctx, "The file is being read.");
        break :blk .{ .file = .{ .tab = tab, .h = &doc.buf.history, .buf = &doc.buf } };
    };
    const all = switch (shown) {
        .file => |f| try text.history_graph.rows(arena, f.h),
        .form => |f| try text.history_graph.rowsOf(arena, try f.steps.parents(arena)),
    };
    var width: usize = 0;
    for (all) |r| width = @max(width, r.cells.len);
    const st = try ctx.state(TabState);
    const row_h = @floor(s.top(.font_size) * 2.2);
    const n: i64 = @intCast(all.len);
    const params: ui.widgets.ScrollListParams = .{
        .flags = .{ .nav = true, .snap = true },
        .dim_px = ctx.rect.size(),
        .row_height_px = row_h,
        .cursor_range = .{ .{}, .{ .min = 1, .max = n } },
        .item_range = .{ .max = n },
    };
    if (st.cursor[1] > n) st.cursor[1] = n;
    _ = try s.push(.focus_active, .on);
    const focused = s.isFocusActive();
    if (st.scroll_pt.settle(s.animation_info.scroll_animation_rate)) s.is_animating = true;
    const sl = try ui.widgets.scrollListBegin(s, &params, &st.scroll_pt, &st.cursor, null);
    _ = s.pop(.focus_active);
    var chosen: ?usize = if (focused and st.cursor[1] >= 1 and s.slotPress(.accept)) @intCast(st.cursor[1] - 1) else null;
    var pressed = false;
    var i = sl.visible_row_range.min;
    while (i < sl.visible_row_range.max) : (i += 1) {
        const index: usize = @intCast(i);
        const sig = try row(fr, s, shown, all[index], width, i + 1 == st.cursor[1], ctx.tab.id, i);
        pressed = pressed or sig.pressed();
        if (sig.clicked()) chosen = index;
    }
    sl.end(s);
    if (pressed) try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
    const c = chosen orelse return;
    const state = try arena.print("{d}", .{all[c].seq});
    switch (shown) {
        .file => |f| try fr.queue.push(specs[0].name, .{ .tab = f.tab.id, .string = state }),
        .form => |f| try fr.queue.push(specs[1].name, .{ .tab = f.tab.id, .string = state }),
    }
}

/// Goes to the state `string` names in the text tab `tab`'s file.
pub fn goTo(fr: *Frame, tab: u64, string: []const u8) Allocator.Error!void {
    const t = fr.textTab(tab) orelse return;
    const d = fr.documents.find(t.expr) orelse return;
    const seq = std.fmt.parseInt(u64, string, 10) catch return;
    if (try d.buf.goTo(seq)) (try fr.panel_frame.states.get(text_view.TabState, t.id)).ed.contain_cursor = true;
}

/// Goes to the state `string` names of the form of the designer tab `tab`.
pub fn goToDesign(fr: *Frame, tab: u64, string: []const u8) Allocator.Error!void {
    const d = fr.designOfTab(tab) orelse return;
    if (d.busy) return;
    const n = std.fmt.parseInt(u32, string, 10) catch return;
    try d.session.goToStep(n);
    d.changed();
}

/// The row of `r`: its lanes in the code font, then its number and what
/// its step did, marked where the text or the form is and where it was saved.
fn row(fr: *Frame, s: *core.State, shown: Shown, r: text.history_graph.Row, width: usize, selected: bool, tab_id: ui.panels.Panel.Id, i: i64) core.Error!core.Signal {
    const fs = s.top(.font_size);
    const arena = s.buildArena();
    const current = switch (shown) {
        .file => |f| r.seq == f.h.currentId(),
        .form => |f| r.seq == f.steps.current(f.buffers),
    };
    if (selected) _ = try s.setNextTag("pop");
    _ = try s.setNext(.child_layout_axis, .x);
    const background = if (selected) flag.draw_background else 0;
    const box = try s.buildBoxFromPrint(flag.clickable | flag.draw_hot_effects | background, "##state_{d}_{d}", .{ tab_id, i });
    _ = try s.push(.parent, box);
    defer _ = s.pop(.parent);
    _ = try s.push(.text_padding, fs * 0.5);
    defer _ = s.pop(.text_padding);
    _ = try s.push(.pref_width, .textDim(1, 1));
    defer _ = s.pop(.pref_width);
    _ = try s.setNext(.font, fr.fonts.code);
    _ = try ui.widgets.label(s, try lanes(arena, r, width, current));
    if (!current) _ = try s.setNextTag("weak");
    _ = try ui.widgets.label(s, try label(fr, arena, shown, r.seq));
    if (shown == .file and r.seq == shown.file.h.saved_id) {
        _ = try s.setNextTag("weak");
        _ = try ui.widgets.label(s, "saved");
    }
    return s.signalFromBox(box);
}

/// What state `seq` is: its number and what its step did; for a step the
/// designer made, the files it changed.
fn label(fr: *const Frame, arena: Allocator, shown: Shown, seq: u64) Allocator.Error![]const u8 {
    switch (shown) {
        .file => |f| {
            if (seq == 0) return "as read";
            if (fr.designs.ofBuffer(f.buf)) |owner| if (owner.design.session.link) |*link| {
                for (link.steps.steps.items) |step| if (step.files[owner.part] == seq) {
                    const other = 1 - owner.part;
                    if (step.files[other] == 0) return arena.print("{d} designer", .{seq});
                    return arena.print("{d} designer, with {s}", .{ seq, fileName(owner.design, other) });
                };
            };
            return arena.print("{d} {s}", .{ seq, kindName(f.h.group(seq).kind) });
        },
        .form => |f| {
            if (seq == 0) return "as opened";
            const files = f.steps.get(@intCast(seq)).files;
            if (files[0] != 0 and files[1] != 0) return arena.print("{d} {s} and {s}", .{ seq, fileName(f.d, 0), fileName(f.d, 1) });
            return arena.print("{d} {s}", .{ seq, fileName(f.d, if (files[0] != 0) 0 else 1) });
        },
    }
}

fn fileName(d: *const Design, part: usize) []const u8 {
    const where = d.where orelse return "";
    return basename(where.paths[part]);
}

/// A row's lanes as text: a dot for the state, filled where the text is,
/// a bar for a lane passing by, and a corner for a lane that joins it;
/// `width` lanes, so that every row's text begins at one column.
fn lanes(arena: Allocator, r: text.history_graph.Row, width: usize, current: bool) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var last_join: usize = 0;
    for (r.cells, 0..) |c, j| if (c == .join) {
        last_join = j;
    };
    for (r.cells, 0..) |c, j| {
        try out.appendSlice(arena, switch (c) {
            .empty => " ",
            .line => "\u{2502}",
            .node => if (current) "\u{25cf}" else "\u{25cb}",
            .join => "\u{2518}",
        });
        // a horizontal line from the state to the joins at its right
        try out.appendSlice(arena, if (j >= r.lane and j < last_join) "\u{2500}" else " ");
    }
    for (r.cells.len..width) |_| try out.appendSlice(arena, "  ");
    return out.items;
}

fn kindName(kind: text.History.Kind) []const u8 {
    return switch (kind) {
        .other => "edit",
        .typing => "typing",
        .deleting => "deleting",
    };
}
