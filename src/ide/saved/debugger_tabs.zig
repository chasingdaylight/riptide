//! What the tabs of the debugger's views keep, beside their fields, as
//! plain data (#787, `tabs.zig`).

const std = @import("std");
const debug = @import("../../debug/__root__.zig");
const eval = @import("../../debug/eval/__root__.zig");
const ui = @import("../../ui/__root__.zig");
const disasm_view = @import("../debugger/disasm/view.zig");
const fields = @import("fields.zig");
const find_bar = @import("../debugger/memory/find_bar.zig");
const memory_view = @import("../debugger/memory/view.zig");
const viz_views = @import("../debugger/viz_views/__root__.zig");
const watch_table = @import("../debugger/watch/table.zig");

const Allocator = std.mem.Allocator;
const Range = eval.core.Range;

/// A bitmap's zoom and place, by its row's key; what a color's view keeps
/// is had from its value again.
pub const Bitmap = struct { key: u64 = 0, last_used: u64 = 0, view: viz_views.bitmap.ViewState = .{} };

pub const Table = struct {
    scroll: ui.core.ScrollPt = .{},
    cursor_key: eval.viz.core.Key = .{},
    cursor_cell: i64 = 0,
    editing: bool = false,
    edit_watch: ?u64 = null,
    bitmaps: []const Bitmap = &.{},
    selected: []const u8 = "",

    pub fn take(arena: Allocator, st: *const watch_table.TabState) Allocator.Error!Table {
        var bitmaps: std.ArrayList(Bitmap) = .empty;
        for (&st.views.slots) |*s| {
            if (s.last_used != 0) try bitmaps.append(arena, .{ .key = s.key, .last_used = s.last_used, .view = s.bitmap });
        }
        return .{
            .scroll = st.scroll_pt,
            .cursor_key = st.cursor_key,
            .cursor_cell = st.cursor_cell,
            .editing = st.editing,
            .edit_watch = st.edit_watch,
            .bitmaps = bitmaps.items,
            .selected = st.selected(),
        };
    }

    pub fn put(self: *const Table, st: *watch_table.TabState) void {
        st.scroll_pt = self.scroll;
        st.cursor_key = self.cursor_key;
        st.cursor_cell = self.cursor_cell;
        st.editing = self.editing;
        st.edit_watch = self.edit_watch;
        for (self.bitmaps[0..@min(self.bitmaps.len, st.views.slots.len)], 0..) |b, i| {
            st.views.slots[i] = .{ .key = b.key, .last_used = b.last_used, .bitmap = b.view };
        }
        st.selected_len = fields.copy(&st.selected_buf, self.selected);
    }
};

pub const Memory = struct {
    scroll: ui.core.ScrollPt = .{},
    cursor: u64 = 0,
    mark: u64 = 0,
    editing: bool = false,
    first_digit: u8 = 0,
    inited: bool = false,
    last_cursor: u64 = 0,
    last_view: Range = .{},
    last_columns: u64 = 0,
    center: bool = true,
    contain: bool = false,
    addr_editing: bool = false,
    go: bool = false,
    go_expr: bool = false,
    find_kind: find_bar.Kind = .text,
    find_backward: bool = false,
    find_hit: Range = .{},

    /// An address asked of a debug adapter is asked for again: `go`.
    pub fn take(st: *const memory_view.TabState) Memory {
        return .{
            .scroll = st.scroll_pt,
            .cursor = st.cur.cursor,
            .mark = st.cur.mark,
            .editing = st.cur.editing,
            .first_digit = st.cur.first_digit,
            .inited = st.inited,
            .last_cursor = st.last_cursor,
            .last_view = st.last_view,
            .last_columns = st.last_columns,
            .center = st.center,
            .contain = st.contain,
            .addr_editing = st.addr_editing,
            .go = st.go or st.asked != null,
            .go_expr = if (st.asked) |a| a.of_bytes else st.go_expr,
            .find_kind = st.find.kind,
            .find_backward = st.find.backward,
            .find_hit = st.find.hit,
        };
    }

    pub fn put(self: Memory, st: *memory_view.TabState) void {
        st.scroll_pt = self.scroll;
        st.cur = .{ .cursor = self.cursor, .mark = self.mark, .editing = self.editing, .first_digit = self.first_digit };
        st.inited = self.inited;
        st.last_cursor = self.last_cursor;
        st.last_view = self.last_view;
        st.last_columns = self.last_columns;
        st.center = self.center;
        st.contain = self.contain;
        st.addr_editing = self.addr_editing;
        st.go = self.go;
        st.go_expr = self.go_expr;
        st.find.kind = self.find_kind;
        st.find.backward = self.find_backward;
        st.find.hit = self.find_hit;
    }
};

pub const Disasm = struct {
    followed: u64 = 0,
    accept: bool = false,
    look_vaddr: u64 = 0,
    look_process: debug.engine.Handle = .{},
    look_gen: u64 = 0,
    goto_vaddr: u64 = 0,

    pub fn take(st: *const disasm_view.TabState) Disasm {
        return .{ .followed = st.followed, .accept = st.accept, .look_vaddr = st.look_vaddr, .look_process = st.look_process, .look_gen = st.look_gen, .goto_vaddr = st.goto_vaddr };
    }

    pub fn put(self: Disasm, st: *disasm_view.TabState) void {
        st.followed = self.followed;
        st.accept = self.accept;
        st.look_vaddr = self.look_vaddr;
        st.look_process = self.look_process;
        st.look_gen = self.look_gen;
        st.goto_vaddr = self.goto_vaddr;
    }
};
