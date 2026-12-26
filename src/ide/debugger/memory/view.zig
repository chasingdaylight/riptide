//! The Memory view (#255): the stopped process's memory, the whole of it
//! or the range of the tab's expression, as rows of bytes with their
//! ASCII text; a cursor and a selection moved by the keyboard and the
//! mouse; the stack, frames, procedures, globals and locals marked over
//! their bytes; bytes typed, pasted and deleted written to the process;
//! the cursor's address edited in the address bar, which Go To Address
//! and Go To Memory open. Ported from
//! `RD_VIEW_UI_FUNCTION_DEF(memory)` (`src/raddbg/raddbg_views.c`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools;
//! its rows in a scroll list, without the reference's commands that
//! center the cursor. Ctrl with the wheel zooms, and a right click opens
//! the view's settings. The bytes under the mouse light the watch cells
//! over them, and a watch cell under it its bytes.

const std = @import("std");
const rstd = @import("rstd");
const debug = @import("../../../debug/__root__.zig");
const eval = @import("../../../debug/eval/__root__.zig");
const ui = @import("../../../ui/__root__.zig");
const annotations = @import("annotations.zig");
const ask_address = @import("ask_address.zig");
const bars = @import("bars.zig");
const find_bar = @import("find_bar.zig");
const go_to = @import("go_to.zig");
const keys = @import("keys.zig");
const marks_mod = @import("marks.zig");
const row_view = @import("row_view.zig");
const settings = @import("settings.zig");
const Evaluator = @import("../Evaluator.zig");
const Offers = @import("../Offers.zig");
const Frame = @import("../../Frame.zig");
const watch_views = @import("../watch/views.zig");

const Allocator = std.mem.Allocator;
const Range = eval.core.Range;
const core = ui.core;
const flag = core.box_flag;
const widgets = ui.widgets;
const Context = ui.panels.View.Context;
const Handle = debug.engine.Handle;

pub const name = "memory";

/// The most a process's memory goes to (`rd_whole_range_from_eval_space`).
pub const whole: Range = .{ .min = 0, .max = 0x7FFFFFFFFFFF };
/// The kernel's half, with 57-bit addresses.
const kernel: Range = .{ .min = 0xff00_0000_0000_0000, .max = 0xffff_ffff_ffff_f000 };
/// A 32-bit process's.
const whole32: Range = .{ .min = 0, .max = 1 << 32 };

/// The half of a kernel's address space that `at` is in.
fn halfOf(at: u64) Range {
    return if (at >= kernel.min) kernel else whole;
}

fn wholeOf(c: *const eval.Ctx) Range {
    return if (c.interp.reg_arch == .x86) whole32 else whole;
}

pub const TabState = struct {
    scroll_pt: core.ScrollPt = .{},
    cur: keys.Cursor = .{},
    inited: bool = false,
    /// The cursor, view and columns of the last frame, to tell changes by.
    last_cursor: u64 = 0,
    last_view: Range = .{},
    last_columns: u64 = 0,
    center: bool = true,
    contain: bool = false,
    /// The address bar was being edited at the last frame.
    addr_editing: bool = false,
    /// Go To Address gave the bar its text, to be gone to at the next frame.
    go: bool = false,
    /// The text is Go To Memory's expression, gone to where it is (#377).
    go_expr: bool = false,
    /// What a debug adapter was asked to evaluate for the address, to be
    /// gone to once it answers (#670).
    asked: ?ask_address.Asked = null,
    buf: [256]u8 = undefined,
    edit: widgets.Edit = .{ .buffer = &.{} },
    find: find_bar.State = .{},
};

/// Go To Address in Memory tab `id`: its address bar edited, with `expr`
/// in it gone to at the next frame where there is one.
pub fn gotoAddress(fr: *Frame, id: ui.panels.Panel.Id, expr: []const u8) Allocator.Error!void {
    const st = try fr.panel_frame.states.get(TabState, id);
    var text_buf: [32]u8 = undefined;
    const text = if (expr.len != 0) expr else std.fmt.bufPrint(&text_buf, "0x{x}", .{st.cur.cursor}) catch unreachable;
    const n = @min(st.buf.len, text.len);
    @memcpy(st.buf[0..n], text[0..n]);
    st.edit = .{ .buffer = &st.buf, .len = n, .cursor = n, .mark = 0 };
    st.addr_editing = true;
    st.go = expr.len != 0;
    st.go_expr = false;
}

/// Go To Memory's `expr` gone to in Memory tab `id` at the next frame.
pub fn goToExpr(fr: *Frame, id: ui.panels.Panel.Id, expr: []const u8) Allocator.Error!void {
    try gotoAddress(fr, id, expr);
    (try fr.panel_frame.states.get(TabState, id)).go_expr = true;
}

/// The bytes selected in Memory tab `id`; null for another tab.
pub fn selectionOf(fr: *Frame, id: ui.panels.Panel.Id) ?Range {
    const t = fr.tree.tabFromId(id) orelse return null;
    if (!std.mem.eql(u8, t.view, name)) return null;
    const st = fr.panel_frame.states.find(TabState, id) orelse return null;
    return keys.selection(st.cur, settings.of(t).cursor_size);
}

/// What Memory tab `id` looks for; null for another tab.
pub fn findOf(fr: *Frame, id: ui.panels.Panel.Id) Allocator.Error!?*find_bar.State {
    const t = fr.tree.tabFromId(id) orelse return null;
    return if (std.mem.eql(u8, t.view, name)) &(try fr.panel_frame.states.get(TabState, id)).find else null;
}

/// The bytes the tab's expression names in `space` (`rd_space_range_from_eval`),
/// or the whole process without one.
pub fn viewRange(c: *eval.Ctx, expr: []const u8, size: u64) eval.core.Error!Range {
    if (expr.len == 0) return wholeOf(c);
    var e = try eval.bundles.evalFromString(c, expr);
    if (e.msgs.max_kind != .null) return wholeOf(c);
    // a register's value is an address
    if (e.space.eql(c.base.thread_reg_space)) e = try eval.bundles.valueEvalFromEval(c, e);
    var r = try eval.bundles.rangeFromEval(c, e) orelse return wholeOf(c);
    if (size != 0) r.max = r.min +| size;
    return r;
}

/// The value of the address bar's `text`; null where it has none.
fn valueOf(c: *eval.Ctx, text: []const u8) eval.core.Error!?u64 {
    const e = try eval.bundles.valueEvalFromEval(c, try eval.bundles.evalFromString(c, text));
    return if (e.msgs.max_kind == .null) e.value.int else null;
}

/// The columns of a row: the setting's, or as many as fit.
pub fn columnsOf(set: settings.Settings, width: f32, d: bars.Dims) u64 {
    if (!set.auto_columns) return set.num_columns;
    const n = (width - d.addr_w - d.glyph_w * 4) / (d.cell_w + d.glyph_w);
    return @intFromFloat(std.math.clamp(@floor(n), 1, 128));
}

pub fn build(ctx: Context) core.Error!void {
    const fr = watch_views.frameOf(ctx) orelse return;
    if (try watch_views.noMemory(ctx, fr)) return;
    if (try watch_views.notStopped(ctx, fr)) return;
    const s = ctx.ui;
    const a = s.buildArena();
    const stopped = fr.debugger.stopped orelse return;
    const cache = s.font_cache orelse return;
    const ev = &fr.debugger.tables.evaluator;
    const c = try ev.scope(s.build_index, watch_views.inputOf(fr));
    if (ev.pending) s.is_animating = true;
    const space = Evaluator.spaceOf(Evaluator.space_kind.memory, stopped.process);
    const set = settings.of(ctx.tab);
    var view = try viewRange(c, ctx.tab.expr, set.size);
    // the half of the address space the cursor is in: no count of rows goes over both
    const has_kernel = std.meta.eql(view, whole) and if (fr.debugger.engine) |*e| e.ctrl.machines.hasKernel(stopped.process) else false;
    if (has_kernel) view = halfOf(set.cursor orelse 0);
    const st = try ctx.state(TabState);
    st.edit.buffer = &st.buf;
    const cursor0 = set.cursor orelse view.min;
    const mark0 = set.mark orelse cursor0;
    const found = try find_bar.build(ctx, fr, c, &st.find, view, keys.selection(.{ .cursor = cursor0, .mark = mark0 }, set.cursor_size));

    // sizes
    const tab_fs = s.top(.font_size);
    const cell_fs = tab_fs * set.zoom;
    const font = fr.fonts.code;
    const glyph_w = try cache.columnSize(font, cell_fs);
    const digits: u8 = if (c.interp.reg_arch == .x86) 8 else 16;
    const d: bars.Dims = .{
        .font = font,
        .tab_fs = tab_fs,
        .cell_fs = cell_fs,
        .bar_h = @floor(tab_fs * 3),
        .row_h = @floor(cell_fs * 2),
        .cell_w = @floor(cell_fs * 2),
        .glyph_w = glyph_w,
        .addr_digits = digits,
        .addr_w = glyph_w * @as(f32, @floatFromInt(digits + 4)),
    };
    const dim: core.PointF32 = .{ .x = ctx.rect.size().x, .y = ctx.rect.size().y - found.height };
    const list_h = @max(d.row_h, dim.y - d.bar_h * 3 - d.row_h);
    const cols = @max(1, columnsOf(set, dim.x, d));
    const last = if (view.max != 0) view.max - 1 else 0;
    const row_count: i64 = @intCast((last -| view.min) / cols + 1);
    const view_rows: i64 = @intFromFloat(list_h / d.row_h);

    // the cursor and the mark, from the settings
    st.cur.cursor = cursor0;
    st.cur.mark = mark0;
    if (st.inited and st.last_cursor != cursor0) {
        st.center = true;
        if (set.track_mark_to_cursor) st.cur.mark = cursor0;
    }
    if (st.inited and (st.last_columns != cols or st.last_view.min != view.min or st.last_view.max != view.max)) st.center = true;

    if (found.typing) st.addr_editing = false;
    if (found.found) |r| {
        st.cur.mark = r.min;
        st.cur.cursor = @max(r.min, r.max -| set.cursor_size);
        st.center = true;
    }

    // the keyboard, while the view has it and the address bar does not
    _ = try s.push(.focus_active, .on);
    const focused = s.isFocusActive() and !st.addr_editing and !found.typing;
    _ = s.pop(.focus_active);
    var failure: ?[]const u8 = null;
    if (focused) {
        if (set.allow_mutation) fr.text_edit_mode = true;
        const p: keys.Params = .{ .num_columns = cols, .cursor_size = set.cursor_size, .allow_edits = set.allow_mutation };
        var it: ?*core.EventNode = null;
        while (s.nextEvent(it)) |n| {
            it = n;
            const t = try keys.take(a, c, space, view.min, &st.cur, p, &n.v);
            if (!t.taken) continue;
            s.eatEvent(n);
            st.contain = true;
            if (t.copied) |text| s.output.clipboard_text = text;
            if (t.failure) |f| failure = f;
        }
    }
    clampCursor(&st.cur, view, cursor0, mark0);

    // scroll to the cursor
    const scroll_max = @max(0, row_count - 1);
    if (st.cur.cursor >= view.min and st.cur.cursor < view.max) {
        const cursor_row: i64 = @intCast((st.cur.cursor - view.min) / cols);
        if (st.center) {
            st.scroll_pt.targetIdx(std.math.clamp(cursor_row - @divTrunc(view_rows, 2) + 1, 0, scroll_max));
            st.scroll_pt.off = 0;
        } else if (st.contain) {
            const lo = st.scroll_pt.idx;
            const hi = lo + view_rows - 1;
            const want_lo = std.math.clamp(cursor_row - 2, 0, scroll_max);
            const want_hi = std.math.clamp(cursor_row + 3, 0, scroll_max);
            const delta = @min(0, want_lo - lo) + @max(0, want_hi - hi);
            st.scroll_pt.targetIdx(std.math.clamp(lo + delta, 0, scroll_max));
        }
    }
    st.center = false;
    st.contain = false;
    const sel = keys.selection(st.cur, set.cursor_size);
    const sel_last: Range = .{ .min = sel.min, .max = sel.max - 1 };

    _ = try s.setNextRect(.{ .min = .{ .x = 0, .y = found.height }, .max = .{ .x = dim.x, .y = found.height + dim.y } });
    _ = try s.setNext(.child_layout_axis, .y);
    const container = try s.buildBoxFromPrint(0, "###memory_view_{d}", .{ctx.tab.id});
    _ = try s.push(.parent, container);
    defer _ = s.pop(.parent);

    // the address bar: an address or an expression, kept as the address
    // a press on the bar edits the address, Return keeps it, Escape leaves it
    const cursor_text = try a.print("0x{x}", .{st.cur.cursor});
    var commit_addr = false;
    if (st.addr_editing) {
        fr.text_edit_mode = true;
        if (s.slotPress(.accept) or st.go) commit_addr = true;
        st.go = false;
        if (s.slotPress(.cancel)) st.addr_editing = false;
    }
    const addr_sig = try bars.address(s, d, &st.edit, st.addr_editing, cursor_text);
    if (st.addr_editing) try fr.debugger.tables.offers.field(s, c, Offers.idOf(ctx.tab.id, "address"), &st.edit, addr_sig.box.rect);
    if (!st.addr_editing and addr_sig.pressed()) {
        const n = @min(st.buf.len, cursor_text.len);
        @memcpy(st.buf[0..n], cursor_text[0..n]);
        st.edit = .{ .buffer = &st.buf, .len = n, .cursor = n, .mark = 0 };
        st.addr_editing = true;
        s.killAction();
    }
    var answer: ?ask_address.Answer = null;
    var reach = view;
    if (commit_addr) {
        st.addr_editing = false;
        const at = if (st.go_expr) try go_to.addressOf(c, st.edit.text()) else try valueOf(c, st.edit.text());
        answer = if (at) |v| .{ .at = v } else if (fr.debugger.dap.session) |ds| try ask_address.begin(ds, c, a, st.edit.text(), st.go_expr) else .{ .failed = ask_address.no_address };
        st.go_expr = false;
    } else if (st.asked) |q| answer = try ask_address.poll(fr.debugger.dap.session, a, q);
    if (answer) |got| {
        st.asked = null;
        switch (got) {
            .waiting => |q| {
                st.asked = q;
                s.is_animating = true;
            },
            .at => |v| {
                st.cur.cursor = v;
                st.cur.mark = v;
                st.center = true;
                // the rows go over to the address's half at the next frame
                if (has_kernel) reach = halfOf(v);
            },
            .failed => |why| failure = why,
        }
    }
    try bars.peeks(s, a, c, d, set, sel.min);
    try bars.header(s, d, cols, sel_last, view.min);

    // the rows in view
    const params: widgets.ScrollListParams = .{
        .dim_px = .{ .x = dim.x, .y = list_h },
        .row_height_px = d.row_h,
        .cursor_range = .{ .{}, .{} },
        .item_range = .{ .max = row_count },
    };
    if (st.scroll_pt.settle(s.animation_info.scroll_animation_rate)) s.is_animating = true;
    const sl = try widgets.scrollListBegin(s, &params, &st.scroll_pt, null, null);
    const vis = sl.visible_row_range;
    const viz: Range = .{
        .min = @min(view.min + @as(u64, @intCast(vis.min)) * cols, view.max),
        .max = @min(view.min + @as(u64, @intCast(vis.max + 1)) * cols, view.max),
    };
    const memory = try a.alloc(u8, @intCast(viz.len()));
    const words = (memory.len + 63) / 64;
    const bad = try a.alloc(u64, words);
    const changed = try a.alloc(u64, words);
    @memset(bad, 0);
    @memset(changed, 0);
    var info: eval.core.SpaceRangeInfo = .{ .byte_bad_flags = bad, .byte_changed_flags = changed };
    if (!c.spaceRead(space, memory, &info, viz)) @memset(bad, std.math.maxInt(u64));
    var marks = try marks_mod.of(fr, c, a, viz, space, bad);
    watch_views.askWanted(fr, s);

    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try s.setNext(.pref_height, .childrenSum(1));
    _ = try s.setNext(.child_layout_axis, .y);
    const rows_box = try s.buildBoxFromString(flag.clickable, "###row_container");
    const sig = s.signalFromBox(rows_box);
    if (sig.hovering()) if (zoomFromWheel(s, set.zoom)) |z| try ctx.setSetting("zoom", try a.print("{d:.1}", .{z}));
    // a right click opens the view's settings, as the reference's lister of them
    if (sig.rightClicked()) try fr.panel_frame.push(.tab_settings, .{ .panel = ctx.tab.panel.id, .tab = ctx.tab.id, .ui_key = rows_box.key });
    var hover: ?u64 = null;
    // a press where it was, though the mouse may have moved on since
    const at = if (sig.pressed()) s.dragStartMouse() else s.mouse;
    if (sig.hovering() or sig.dragging()) hover = byteAt(at, rows_box.rect.min, d, cols, viz.min);
    if (sig.pressed()) {
        st.addr_editing = false;
        st.find.query.contents_focused = true;
        try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
    }
    if (sig.dragging() or sig.rightClicked()) if (hover) |h| {
        st.cur.cursor = std.math.clamp(h, view.min, last);
        if (sig.pressed()) st.cur.mark = st.cur.cursor;
    };
    if (hover) |h| fr.debugger.rich_hover.next = .{
        .space = space,
        .range = if (sig.dragging() and !sig.pressed()) keys.selection(st.cur, set.cursor_size) else .{ .min = h, .max = h +| 1 },
        .tab = ctx.tab.id,
    };
    const lit = fr.debugger.rich_hover.rangeIn(ctx.tab.id, space);
    _ = try s.push(.parent, rows_box);
    var r = vis.min;
    while (r < vis.max) : (r += 1) {
        const row_min = view.min + @as(u64, @intCast(r)) * cols;
        if (row_min >= view.max) break;
        try row_view.build(s, a, d, .{ .min = row_min, .max = @min(row_min + cols, view.max) }, .{
            .memory = memory,
            .bad = bad,
            .changed = changed,
            .viz = viz,
            .marks = &marks,
            .sel_last = sel_last,
            .view_min = view.min,
            .cols = cols,
            .row = @intCast(r),
            .hover = hover,
            .lit = lit,
            .edit_digit = if (st.cur.editing) st.cur.first_digit else null,
            .cursor = st.cur.cursor,
            .weak_cells = !set.allow_mutation,
        });
    }
    _ = s.pop(.parent);
    sl.end(s);
    try bars.footer(s, d, &marks, st.cur.cursor, sel.len());

    if (failure orelse found.say) |f| fr.setStatus(f);
    clampCursor(&st.cur, reach, cursor0, mark0);
    if (st.cur.cursor != cursor0) try ctx.setSetting("cursor", try a.print("0x{x}", .{st.cur.cursor}));
    if (st.cur.mark != mark0 or set.mark == null) try ctx.setSetting("mark", try a.print("0x{x}", .{st.cur.mark}));
    st.last_cursor = st.cur.cursor;
    st.last_view = view;
    st.last_columns = cols;
    st.inited = true;
}

/// The zoom after Ctrl with the wheel, a tenth a notch within [0.5, 2],
/// those events eaten; null where there were none ("ctrl+scroll -> change
/// font size").
pub fn zoomFromWheel(s: *core.State, zoom: f32) ?f32 {
    var z = zoom;
    var any = false;
    var it: ?*core.EventNode = null;
    while (s.nextEvent(it)) |n| {
        it = n;
        const ev = &n.v;
        if (ev.kind != .scroll or ev.modifiers & core.wm.modifier.ctrl == 0) continue;
        s.eatEvent(n);
        any = true;
        if (ev.delta_2f32.y < 0) z += 0.1 else if (ev.delta_2f32.y > 0) z -= 0.1;
    }
    return if (any) std.math.clamp(z, 0.5, 2) else null;
}

/// The cursor and the mark kept in the view, where they moved.
fn clampCursor(cur: *keys.Cursor, view: Range, cursor0: u64, mark0: u64) void {
    const last = if (view.max != 0) view.max - 1 else 0;
    if (cur.cursor != cursor0) cur.cursor = std.math.clamp(cur.cursor, view.min, @max(view.min, last));
    if (cur.mark != mark0) cur.mark = std.math.clamp(cur.mark, view.min, @max(view.min, last));
}

/// The byte under `mouse`, among the cells, else the ASCII text.
fn byteAt(mouse: core.PointF32, origin: core.PointF32, d: bars.Dims, cols: u64, first: u64) u64 {
    const rel_x = mouse.x - origin.x;
    const row: u64 = @intFromFloat(@max(0, mouse.y - origin.y) / d.row_h);
    var col: u64 = @intFromFloat(@max(0, rel_x - d.addr_w) / d.cell_w);
    if (col >= cols) {
        const ascii_x = d.addr_w + d.cell_w * @as(f32, @floatFromInt(cols)) + d.glyph_w * 1.5;
        col = @min(cols - 1, @as(u64, @intFromFloat(@max(0, rel_x - ascii_x) / d.glyph_w)));
    }
    return first + row * cols + col;
}
