//! The watch table: a collection's rows as a scroll list of rows of cells,
//! the collection's root implicit (expanded, its own row not shown), each
//! row indented by its depth with an expander where it expands, a cursor
//! on a row's cell moved by the keyboard, and an editable cell edited in
//! place after a double click, Return or typing. Ported from the watch
//! view of `rd_view_ui` (`src/raddbg/raddbg_core.c`: "decide if root
//! should be implicit", "state -> viz blocks", "build table", "build all
//! cells") and `rd_cell` (`src/raddbg/raddbg_widgets.c`: the indent and
//! the expander), commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright
//! (c) Epic Games Tools; without the reference's drag and drop, multiple
//! cursors, locks and sliders. A view's row (a bitmap, a color) is one
//! item several rows high, which the view draws in.

const std = @import("std");
const eval = @import("../../../debug/eval/__root__.zig");
const ui = @import("../../../ui/__root__.zig");
const boundaries = @import("boundaries.zig");
const cells = @import("cells.zig");
const collections = @import("../collections.zig");
const filter = @import("filter.zig");
const debug = @import("../../../debug/__root__.zig");
const snapshot = @import("../snapshot.zig");
const cmd_sets = @import("../cmd_sets.zig");
const Evaluator = @import("../Evaluator.zig");
const Offers = @import("../Offers.zig");
const RichHover = @import("../RichHover.zig");
const schemas = @import("../schemas.zig");
const viz_views = @import("../viz_views/__root__.zig");

const Allocator = std.mem.Allocator;
const Handle = debug.engine.Handle;
const viz = eval.viz.core;
const View = eval.viz.View;
const core = ui.core;
const flag = core.box_flag;
const ef = core.event_flag;
const widgets = ui.widgets;
const Context = ui.panels.View.Context;

/// A table's tab state: its scrolling, its cursor, the edit and the query
/// row.
pub const TabState = struct {
    scroll_pt: core.ScrollPt = .{},
    /// The cursor's row, by key, and its cell.
    cursor_key: viz.Key = .{},
    cursor_cell: i64 = 0,
    editing: bool = false,
    /// The watch of the row being edited, if it is one.
    edit_watch: ?u64 = null,
    buf: [512]u8 = undefined,
    edit: widgets.Edit = .{ .buffer = &.{} },
    filter: filter.State = .{},
    /// What the rows' views keep.
    views: viz_views.Slots = .{},
    /// The cursor's expression while the table had the focus, for Go To
    /// Memory (`rd_regs()->expr` of the watch view).
    selected_buf: [512]u8 = undefined,
    selected_len: usize = 0,

    pub fn selected(self: *const TabState) []const u8 {
        return self.selected_buf[0..self.selected_len];
    }

    fn select(self: *TabState, expr: []const u8) void {
        self.selected_len = @min(expr.len, self.selected_buf.len);
        @memcpy(self.selected_buf[0..self.selected_len], expr[0..self.selected_len]);
    }
};

pub const Options = struct {
    /// The collection shown, as an expression (`query:locals`).
    query: []const u8,
    rules: *const viz.ExpandRuleTable,
    /// The bytes under the mouse, lit in the views that show them.
    rich_hover: ?*RichHover = null,
    /// The names offered while an expression is typed.
    offers: ?*Offers = null,
    /// The frame selected, for a call stack's mark.
    selected_frame: ?u64 = null,
    /// The rows a collection keeps: those whose names hold its parts.
    filter: []const u8 = "",
    /// The query's own row is shown, as the hover's (`explicit_root`).
    explicit_root: bool = false,
};

/// An edit ended with `text`: of a watch row, or of a value.
pub const Committed = struct { watch: ?u64 = null, value: eval.core.Eval = .nil, text: []const u8 };

/// A switch flipped: the boolean's space, and its new state.
pub const Toggled = struct { space: eval.core.Space, on: bool };

/// The target to launch, by its index, and whether to stop at its entry.
pub const Launch = struct { target: usize, into: bool };

/// What the table's rows did, for the view to apply.
pub const Outcome = struct {
    /// An edit ended: of a watch row, its watch or
    /// `collections.new_row_id` for a new one; or of a value cell.
    committed: ?Committed = null,
    /// A watch row's Delete.
    deleted: ?u64 = null,
    /// A call stack's frame clicked or taken with Return.
    chosen_frame: ?u64 = null,
    /// The thread it is of, where it is in that thread's row.
    chosen_frame_thread: ?Handle = null,
    /// A thread's row clicked or taken with Return.
    chosen_thread: ?Handle = null,
    /// A switch flipped.
    toggled: ?Toggled = null,
    /// A settings entry's row's Delete.
    deleted_cfg: ?snapshot.CfgRef = null,
    /// A breakpoint's button that maps its file's folder, by its index.
    map_source_of: ?usize = null,
    /// A command's row clicked or taken with Return.
    command: ?cmd_sets.Kind = null,
    /// A target's button that launches it.
    launch: ?Launch = null,
    /// A cell is being edited, or would take typing: text goes to the table.
    text_input: bool = false,
    /// A row was pressed: the view's panel takes the focus.
    pressed: bool = false,
    /// A right click on a cell of the debuggee's: the box of the cell, for
    /// the lister of the commands on its expression.
    eval_menu: ?core.Key = null,
};

/// The key of the root's row, which the implicit root expands.
fn rootRowKey() viz.Key {
    return viz.Key.make(viz.Key.root().hash(), 1);
}

/// The block tree of `query`, its root expanded, and its ranges with the
/// root's own left out unless the root is explicit; `count` visual rows
/// and `items` rows, a view's many rows one item.
pub const Tree = struct { tree: viz.BlockTree, ranges: viz.BlockRangeList, count: u64, items: u64 };

pub fn treeOf(c: *eval.Ctx, a: Allocator, view: *View, opts: Options) core.Error!Tree {
    try view.setExpansion(viz.Key.root(), rootRowKey(), true);
    const root = try eval.bundles.evalFromString(c, opts.query);
    const tree = try eval.viz.blocks.fromEval(c, a, opts.rules, view, opts.filter, root);
    var ranges = try eval.viz.coords.rangeListFromTree(a, a, &tree);
    if (opts.explicit_root) return .{ .tree = tree, .ranges = ranges, .count = tree.total_row_count, .items = tree.total_item_count };
    if (ranges.items.len != 0) ranges.items = ranges.items[1..];
    return .{ .tree = tree, .ranges = ranges, .count = tree.total_row_count -| 1, .items = tree.total_item_count -| 1 };
}

/// The scroll list's blocks of rows: a view's rows are one item.
fn rowBlocks(a: Allocator, ranges: *const viz.BlockRangeList) Allocator.Error![]const widgets.ScrollListRowBlock {
    const out = try a.alloc(widgets.ScrollListRowBlock, ranges.items.len);
    for (ranges.items, out) |r, *b| b.* = .{ .row_count = r.range.len(), .item_count = if (r.block.viz_expand_info.single_item) 1 else r.range.len() };
    return out;
}

pub fn build(ctx: Context, c: *eval.Ctx, view: *View, opts: Options) core.Error!Outcome {
    const s = ctx.ui;
    const a = s.buildArena();
    const st = try ctx.state(TabState);
    st.edit.buffer = &st.buf;
    var out: Outcome = .{};
    const t = try treeOf(c, a, view, opts);
    const count: i64 = @intCast(t.count);
    const items: i64 = @intCast(t.items);

    _ = try s.push(.focus_active, .on);
    const focused = s.isFocusActive();
    _ = s.pop(.focus_active);

    // the cursor, by number, from its key
    var num: i64 = if (st.cursor_key.eql(.zero)) 0 else @intCast(eval.viz.coords.numFromKey(&t.ranges, st.cursor_key));
    if (num > items) num = 0;
    const cursor_row = if (num >= 1) try eval.viz.rows.rowFromNum(c, a, view, &t.ranges, @intCast(num)) else null;
    const cursor_info = if (cursor_row) |*r| try cells.rowInfo(c, a, opts.rules, r) else null;
    if (cursor_info) |ci| st.cursor_cell = std.math.clamp(st.cursor_cell, 0, @as(i64, @intCast(ci.cells.len)) - 1);
    const cursor_cell: ?*const cells.Cell = if (cursor_info) |ci| &ci.cells[@intCast(st.cursor_cell)] else null;
    const cursor_editable = if (cursor_cell) |cc| cc.flags.can_edit else false;
    if (focused) st.select(if (cursor_cell) |cc| try eval.bundles.fullExprStringFromKey(c, a, cc.eval.key) else "");

    // Return, Delete and typing on the cursor's cell, before the list's moves
    if (focused and !st.editing) if (cursor_row) |*r| if (cursor_info) |ci| {
        if (s.slotPress(.accept)) {
            if (try activate(&out, &ci, cursor_cell)) {} else if (cursor_editable) {
                try beginEdit(c, a, st, r, cursor_cell, ci.watch, "");
            } else if (ci.frame) |f| {
                out.chosen_frame = f;
                out.chosen_frame_thread = ci.frame_thread;
            } else if (threadOf(c, &ci)) |h| {
                out.chosen_thread = h;
            } else if (ci.can_expand) {
                try view.setExpansion(r.block.key, r.key, !view.expansionFromKey(r.key));
            }
        }
        var it: ?*core.EventNode = null;
        while (s.nextEvent(it)) |n| {
            it = n;
            if (n.v.kind == .edit and n.v.flags & ef.delete != 0) if (ci.watch) |w| {
                s.eatEvent(n);
                if (w != collections.new_row_id) out.deleted = w;
            } else if (ci.cfg) |ref| {
                s.eatEvent(n);
                out.deleted_cfg = ref;
            };
            if (n.v.kind == .text and cursor_editable and n.v.string.len != 0) {
                s.eatEvent(n);
                try beginEdit(c, a, st, r, cursor_cell, ci.watch, n.v.string);
                // the line edit takes the rest
                break;
            }
        }
    };
    if (focused and cursor_editable) out.text_input = true;

    // the list, its cursor moved by the keyboard unless a cell is edited
    const fs = s.top(.font_size);
    const row_h = @floor(fs * 2.2);
    var cursor: widgets.ScrollListPoint = .{ st.cursor_cell, num };
    _ = try s.push(.focus_active, .on);
    const params: widgets.ScrollListParams = .{
        .flags = .{ .nav = !st.editing, .snap = true },
        .dim_px = ctx.rect.size(),
        .row_height_px = row_h,
        .cursor_range = .{ .{ .max = 8 }, .{ .max = items } },
        .item_range = .{ .max = count },
        .cursor_min_is_empty_selection = .{ false, true },
        .row_blocks = try rowBlocks(a, &t.ranges),
    };
    if (st.scroll_pt.settle(s.animation_info.scroll_animation_rate)) s.is_animating = true;
    const sl = try widgets.scrollListBegin(s, &params, &st.scroll_pt, &cursor, null);
    _ = s.pop(.focus_active);
    if (sl.cursor_moved) {
        st.cursor_cell = cursor[0];
        num = cursor[1];
        st.cursor_key = if (num >= 1) eval.viz.coords.keyFromNum(&t.ranges, @intCast(num)) else .{};
        st.editing = false;
    }

    // the rows in view
    const contents_w = ctx.rect.size().x - @floor(fs * 1.5);
    const vis = sl.visible_row_range;
    const list = try eval.viz.rows.windowedFromBlockRanges(c, a, view, &t.ranges, .{ .min = @intCast(vis.min + 1), .max = @intCast(vis.max + 1) });
    const string_params: viz.StringParams = .{ .flags = viz.StringFlag.read_only_display_rules };
    // the rows' cells and their shares, then the boundaries between them
    const infos = try a.alloc(cells.RowInfo, list.rows.len);
    const keys = try a.alloc(u64, list.rows.len);
    for (list.rows, infos, keys) |*wr, *info, *key| {
        info.* = try cells.rowInfo(c, a, opts.rules, &wr.row);
        boundaries.apply(info, ctx.tab);
        key.* = wr.row.key.hash();
    }
    try boundaries.build(ctx, infos, keys, row_h, contents_w);
    for (list.rows, infos, 0..) |*wr, info, local| {
        const row = &wr.row;
        const row_num = list.count_before_semantic + local + 1;
        const depth = row.block.depth() -| 1;
        const selected = row_num == num;
        const row_hash = row.key.hash();

        if (row_num & 1 == 0) _ = try s.setNextTag("alt");
        _ = try s.setNext(.pref_width, .px(contents_w, 1));
        _ = try s.setNext(.pref_height, .px(row_h * @as(f32, @floatFromInt(row.visual_size)), 1));
        _ = try s.setNext(.child_layout_axis, .x);
        const row_flags = flag.clickable | (if (row_num & 1 == 0) flag.draw_background else 0);
        const row_box = try s.buildBoxFromPrint(row_flags, "###watch_row_{d}_{x}", .{ ctx.tab.id, row_hash });
        _ = try s.push(.parent, row_box);
        if (depth > 0) _ = try s.pushTag("weak");
        var expanded = view.expansionFromKey(row.key);
        const was_expanded = expanded;
        for (info.cells, 0..) |*cell, x| {
            const cell_selected = selected and @as(i64, @intCast(x)) == st.cursor_cell;
            const width = if (cell.em != 0) @floor(cell.em * fs) else cell.pct * boundaries.room(&info, contents_w, fs);
            const editing_here = cell_selected and st.editing;
            const bytes = cells.bytesOf(c, cell);
            const lit = if (opts.rich_hover) |h| if (bytes) |b| h.lights(ctx.tab.id, cell.eval.space, b) else false else false;
            if (cell_selected or lit) _ = try s.setNextTag("pop");
            _ = try s.setNext(.pref_width, .px(width, 1));
            if (cell.kind == .view_ui) _ = try s.setNext(.pref_height, .px(row_h * @as(f32, @floatFromInt(row.visual_size)), 1));
            _ = try s.setNext(.child_layout_axis, .x);
            const cell_flags = flag.clickable | flag.draw_side_left | (if (cell_selected or lit) flag.draw_background else 0) | (if (cell.kind == .view_ui) flag.clip else 0);
            const cell_box = try s.buildBoxFromPrint(cell_flags, "###watch_cell_{x}_{d}", .{ row_hash, x });
            _ = try s.push(.parent, cell_box);
            if (cell.flags.indented) {
                for (0..@intCast(depth)) |_| {
                    _ = try s.setNext(.flags, flag.draw_side_left);
                    _ = try s.spacer(s.em(1, 1));
                }
                if (info.can_expand) {
                    _ = try s.setNext(.pref_width, .px(@floor(fs * 2), 1));
                    const sig = try widgets.expander(s, expanded, "###expander");
                    if (sig.pressed()) expanded = !expanded;
                } else _ = try s.spacer(.px(@floor(fs * 2), 1));
            }
            if (cell.kind == .view_ui) {
                if (info.view) |kind| if (try viewCell(s, c, st, wr, kind, cell, width, row_h)) |text| {
                    out.committed = .{ .value = cell.eval, .text = text };
                };
            } else if (editing_here) {
                out.text_input = true;
                if (try editCell(s, st, c, if (takesNames(cell)) opts.offers else null, Offers.idOf(ctx.tab.id, try a.print("{x}_{d}", .{ row_hash, x })))) |done| {
                    if (done) out.committed = try commit(a, st, cell);
                }
            } else if (cell.flags.toggle) {
                const on = try cells.toggled(c, cell);
                _ = try s.setNext(.text_alignment, .center);
                if ((try widgets.toggleSwitch(s, on, "###toggle")).pressed()) out.toggled = .{ .space = cell.eval.space, .on = !on };
            } else try cellContents(c, s, a, row, cell, &string_params, isSelectedFrame(c, &info, opts.selected_frame));
            _ = s.pop(.parent);
            const sig = s.signalFromBox(cell_box);
            if (sig.hovering()) if (opts.rich_hover) |h| if (bytes) |b| {
                h.next = .{ .space = cell.eval.space, .range = b, .tab = ctx.tab.id };
            };
            if (sig.pressed()) {
                out.pressed = true;
                if (!editing_here) {
                    if (st.editing) out.committed = try commit(a, st, cursor_cell);
                    st.editing = false;
                    st.cursor_key = row.key;
                    st.cursor_cell = @intCast(x);
                    num = @intCast(row_num);
                }
            }
            // a right click on the debuggee's value: the commands on it
            if (sig.rightClicked() and !editing_here and inDebuggee(cell.eval.space)) {
                out.pressed = true;
                if (st.editing) out.committed = try commit(a, st, cursor_cell);
                st.editing = false;
                st.cursor_key = row.key;
                st.cursor_cell = @intCast(x);
                num = @intCast(row_num);
                st.select(try eval.bundles.fullExprStringFromKey(c, a, cell.eval.key));
                out.eval_menu = cell_box.key;
            }
            if (sig.doubleClicked() and cell.flags.can_edit and !st.editing) try beginEdit(c, a, st, row, cell, info.watch, "");
            if (sig.clicked()) if (try activate(&out, &info, cell)) {} else if (info.frame) |f| {
                out.chosen_frame = f;
                out.chosen_frame_thread = info.frame_thread;
            } else if (cell.flags.title) if (threadOf(c, &info)) |h| {
                out.chosen_thread = h;
            };
        }
        if (depth > 0) _ = s.popTag();
        _ = s.pop(.parent);
        if (expanded != was_expanded) try view.setExpansion(row.block.key, row.key, expanded);
    }
    sl.end(s);
    return out;
}

/// Whether `space` is a process's memory or a thread's registers, or a debug
/// adapter's value.
fn inDebuggee(space: eval.core.Space) bool {
    return space.kind == Evaluator.space_kind.memory or space.kind == Evaluator.space_kind.registers or space.kind == Evaluator.space_kind.meta_dap;
}

/// A view's cell: the whole of its rows, those out of the window clipped
/// away, drawn by the view; the text it gives the value, if any.
fn viewCell(s: *core.State, c: *eval.Ctx, st: *TabState, wr: *const viz.WindowedRow, kind: viz_views.Kind, cell: *const cells.Cell, width: f32, row_h: f32) core.Error!?[]const u8 {
    const total: f32 = @floatFromInt(wr.visual_size_skipped + wr.row.visual_size + wr.visual_size_chopped);
    _ = try s.setNext(.fixed_y, -@as(f32, @floatFromInt(wr.visual_size_skipped)) * row_h);
    _ = try s.setNext(.fixed_height, total * row_h);
    _ = try s.setNext(.pref_width, .px(width, 1));
    const box = try s.buildBoxFromPrint(flag.clip | flag.clickable | flag.floating_y, "###view_{x}", .{wr.row.key.hash()});
    _ = try s.push(.parent, box);
    defer _ = s.pop(.parent);
    const slot = st.views.get(wr.row.key.hash(), s.build_index);
    return viz_views.build(s, c, kind, cell.eval, .{ .x = width, .y = total * row_h }, slot);
}

/// Does what a command's row or the button `cell` is for; whether it is one.
fn activate(out: *Outcome, info: *const cells.RowInfo, cell: ?*const cells.Cell) core.Error!bool {
    if (info.command) |k| {
        out.command = k;
        return true;
    }
    const b = (cell orelse return false).button orelse return false;
    const ref = info.cfg orelse return false;
    switch (b) {
        .launch_and_run, .launch_and_step_into => out.launch = .{ .target = ref.index, .into = b == .launch_and_step_into },
        .map_source_folder => out.map_source_of = ref.index,
        .remove => out.deleted_cfg = ref,
    }
    return true;
}

/// Whether a row is the frame selected, of the thread selected.
fn isSelectedFrame(c: *const eval.Ctx, info: *const cells.RowInfo, selected: ?u64) bool {
    if (info.frame == null or info.frame != selected) return false;
    const h = info.frame_thread orelse return true;
    return if (Evaluator.fromCtx(c)) |ev| h.eql(ev.input.thread) else false;
}

/// What a cell shows: its icons and text, or a call stack's mark.
fn cellContents(c: *eval.Ctx, s: *core.State, a: Allocator, row: *const viz.Row, cell: *const cells.Cell, params: *const viz.StringParams, selected_frame: bool) core.Error!void {
    if (cell.kind == .call_stack_frame) {
        if (selected_frame) {
            _ = try s.setNext(.text_alignment, .center);
            _ = try s.setNext(.pref_width, .pct(1, 0));
            _ = try ui.icons.label(s, .right_arrow);
        }
        return;
    }
    const text = try cells.cellText(c, a, row, cell, params);
    if (text.icons.len != 0) _ = try s.spacer(s.em(0.5, 1));
    for (text.icons) |icon| {
        switch (icon.style) {
            .weak => _ = try s.setNextTag("weak"),
            .bad => _ = try s.setNextTag("bad"),
            .plain => {},
        }
        _ = try s.setNext(.text_alignment, .center);
        _ = try s.setNext(.pref_width, s.em(1.5, 1));
        _ = try ui.icons.label(s, icon.kind);
    }
    _ = try s.push(.text_padding, s.top(.font_size) * 0.5);
    defer _ = s.pop(.text_padding);
    if (text.expr.len != 0) {
        _ = try s.setNext(.pref_width, .textDim(1, 1));
        _ = try widgets.label(s, text.expr);
    }
    if (text.is_error or text.weak) _ = try s.setNextTag("weak");
    _ = try s.setNext(.pref_width, if (text.after != null) .textDim(1, 0) else .pct(1, 0));
    _ = try widgets.label(s, text.value);
    if (text.after) |after| {
        // drawn in its tag's background color, as the reference's extras
        _ = try s.pushTag(after.tag);
        const color = try s.colorFromName("background");
        _ = s.popTag();
        _ = try s.setNext(.text_color, color);
        _ = try s.setNext(.pref_width, .textDim(1, 1));
        _ = try ui.icons.label(s, after.kind);
    }
}

/// The thread whose own row `info` is.
fn threadOf(c: *eval.Ctx, info: *const cells.RowInfo) ?Handle {
    const h = info.entity orelse return null;
    const ev = Evaluator.fromCtx(c) orelse return null;
    const e = snapshot.entityOf(ev.entities, h) orelse return null;
    return if (e.schema == .thread) h else null;
}

/// Begins editing `row`'s cell `cell`, the row of `watch` if it is one,
/// with its expression, or with `typed` in place of it.
fn beginEdit(c: *eval.Ctx, a: Allocator, st: *TabState, row: *const viz.Row, cell: ?*const cells.Cell, watch: ?u64, typed: []const u8) core.Error!void {
    const cc = cell orelse return;
    const pre = if (typed.len != 0) typed else (try cells.cellText(c, a, row, cc, &.{})).value;
    const len = @min(st.buf.len, pre.len);
    @memcpy(st.buf[0..len], pre[0..len]);
    st.edit = .{ .buffer = &st.buf, .len = len, .cursor = len, .mark = if (typed.len != 0) len else 0 };
    st.editing = true;
    // the value of a watch is the debuggee's
    st.edit_watch = if (cc.flags.expr) watch else null;
    st.cursor_key = row.key;
}

/// Whether what is typed in `cell` is an expression: a watch's, a value of
/// the debuggee's, or a breakpoint's condition or address.
fn takesNames(cell: *const cells.Cell) bool {
    if (cell.flags.expr or inDebuggee(cell.eval.space)) return true;
    const ref = snapshot.cfgOfSpace(cell.eval.space) orelse return false;
    const n = cell.eval.space.u64s[1];
    return ref.schema == .breakpoint and (n == schemas.num(.breakpoint, "condition") or n == schemas.num(.breakpoint, "address_location"));
}

/// The line edit of the cell being edited, with the focus: true when
/// Return commits it, false when Escape cancels it, null while it goes on.
/// `offers` names while it is typed, where the cell takes them.
fn editCell(s: *core.State, st: *TabState, c: *eval.Ctx, offers: ?*Offers, id: u64) core.Error!?bool {
    _ = try s.push(.focus_hot, .on);
    defer _ = s.pop(.focus_hot);
    _ = try s.push(.focus_active, .on);
    defer _ = s.pop(.focus_active);
    _ = try s.setNext(.pref_width, .pct(1, 0));
    const sig = try widgets.lineEditFocused(s, &st.edit, "###watch_edit");
    if (offers) |o| try o.field(s, c, id, &st.edit, sig.box.rect);
    if (s.slotPress(.accept)) {
        st.editing = false;
        return true;
    }
    if (s.slotPress(.cancel)) {
        st.editing = false;
        return false;
    }
    return null;
}

/// The edit as committed: of a watch's row, or of the value of `cell`, the
/// cell edited; an edit left by a click elsewhere commits, as the
/// reference's does.
fn commit(a: Allocator, st: *const TabState, cell: ?*const cells.Cell) Allocator.Error!?Committed {
    const text = try a.dupe(u8, st.edit.text());
    if (st.edit_watch) |w| return .{ .watch = w, .text = text };
    const cc = cell orelse return null;
    if (cc.flags.expr or cc.kind != .eval) return null;
    return .{ .value = cc.eval, .text = text };
}
