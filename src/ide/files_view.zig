//! The Files view: the working folder's folders and files, folders first;
//! a click on a folder goes into it (`..` goes back up), and a click on a
//! file opens it in a text tab. The folder is read again when the IDE
//! writes a file and when the window is activated, which shows files written
//! since, by RIPTIDE or another program.

const std = @import("std");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const core = ui.core;
const flag = core.box_flag;
const path = Io.Dir.path;
const Context = ui.panels.View.Context;

pub const Entry = struct { name: []const u8, is_dir: bool };

/// The folder shown and its entries, read again when the folder changes.
pub const Browser = struct {
    arena: std.heap.ArenaAllocator,
    /// Relative to the working folder; "" is the working folder.
    dir: []const u8 = "",
    entries: []const Entry = &.{},
    loaded: bool = false,
    failed: bool = false,

    pub fn init(gpa: Allocator) Browser {
        return .{ .arena = .init(gpa) };
    }

    pub fn deinit(self: *Browser) void {
        self.arena.deinit();
    }

    /// Goes into `name`, a folder of the one shown, or up for `..`.
    pub fn enter(self: *Browser, name: []const u8) Allocator.Error!void {
        const a = self.arena.allocator();
        const next = if (std.mem.eql(u8, name, ".."))
            path.dirname(self.dir) orelse ""
        else if (self.dir.len == 0)
            name
        else
            try path.join(a, &.{ self.dir, name });
        try self.show(next);
    }

    /// Reads the folder again at the next build, to show files written in
    /// it since it was read.
    pub fn refresh(self: *Browser) Allocator.Error!void {
        if (!self.loaded) return;
        try self.show(self.dir);
    }

    /// Shows the folder `dir`, to be read at the next `load`.
    fn show(self: *Browser, dir: []const u8) Allocator.Error!void {
        // the entries go with the arena; the folder is kept
        var fresh: std.heap.ArenaAllocator = .init(self.arena.child_allocator);
        errdefer fresh.deinit();
        const kept = try fresh.allocator().dupe(u8, dir);
        self.arena.deinit();
        self.* = .{ .arena = fresh, .dir = kept };
    }

    /// The path of `name` in the folder shown.
    pub fn pathOf(self: *const Browser, arena: Allocator, name: []const u8) Allocator.Error![]const u8 {
        if (self.dir.len == 0) return arena.dupe(u8, name);
        return path.join(arena, &.{ self.dir, name });
    }

    /// Reads the folder if it has not been read.
    pub fn load(self: *Browser, io: Io) Allocator.Error!void {
        if (self.loaded) return;
        self.loaded = true;
        const a = self.arena.allocator();
        var list: std.ArrayList(Entry) = .empty;
        if (self.dir.len != 0) try list.append(a, .{ .name = "..", .is_dir = true });
        var d = Io.Dir.cwd().openDir(io, if (self.dir.len == 0) "." else self.dir, .{ .iterate = true }) catch {
            self.failed = true;
            self.entries = list.items;
            return;
        };
        defer d.close(io);
        var it = d.iterate();
        while (it.next(io) catch null) |e| {
            const is_dir = e.kind == .directory;
            if (!is_dir and e.kind != .file and e.kind != .sym_link) continue;
            if (e.name.len != 0 and e.name[0] == '.') continue;
            try list.append(a, .{ .name = try a.dupe(u8, e.name), .is_dir = is_dir });
        }
        const first: usize = if (self.dir.len != 0) 1 else 0;
        std.mem.sort(Entry, list.items[first..], {}, lessThan);
        self.entries = list.items;
    }

    fn lessThan(_: void, a: Entry, b: Entry) bool {
        if (a.is_dir != b.is_dir) return a.is_dir;
        return std.ascii.lessThanIgnoreCase(a.name, b.name);
    }
};

/// A Files tab's scrolling and selected row, which start again in each
/// folder.
pub const TabState = struct {
    scroll_pt: core.ScrollPt = .{},
    cursor: ui.widgets.ScrollListPoint = .{ 0, 0 },
    /// The folder they are for.
    dir_hash: u64 = 0,
};

/// Builds the view: a row a folder or file, in a list that scrolls, by its
/// bar or the wheel, and whose selected row the arrows move and Return
/// opens while the panel has the focus.
pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const p = ctx.user orelse return;
    const fr: *Frame = @ptrCast(@alignCast(p));
    const b = &fr.browser;
    if (fr.io) |io| try b.load(io);
    const st = try ctx.state(TabState);
    const dir_hash = std.hash_map.hashString(b.dir);
    if (st.dir_hash != dir_hash) st.* = .{ .dir_hash = dir_hash };
    const row_h = @floor(s.top(.font_size) * 2.2);
    var dim = ctx.rect.size();
    if (b.failed) {
        _ = try s.setNext(.pref_height, .px(row_h, 1));
        _ = try s.setNext(.text_padding, s.top(.font_size));
        _ = try s.setNextTag("weak");
        _ = try ui.widgets.label(s, "This folder cannot be read.");
        dim.y = @max(0, dim.y - row_h);
    }
    const n: i64 = @intCast(b.entries.len);
    const params: ui.widgets.ScrollListParams = .{
        .flags = .{ .nav = true, .snap = true },
        .dim_px = dim,
        .row_height_px = row_h,
        .cursor_range = .{ .{}, .{ .min = 1, .max = n } },
        .item_range = .{ .max = n },
    };
    _ = try s.push(.focus_active, .on);
    const focused = s.isFocusActive();
    // the scroll offset settles toward its index
    if (st.scroll_pt.settle(s.animation_info.scroll_animation_rate)) s.is_animating = true;
    const sl = try ui.widgets.scrollListBegin(s, &params, &st.scroll_pt, &st.cursor, null);
    _ = s.pop(.focus_active);
    var chosen: ?usize = if (focused and st.cursor[1] >= 1 and s.slotPress(.accept)) @intCast(st.cursor[1] - 1) else null;
    var pressed = false;
    var i = sl.visible_row_range.min;
    while (i < sl.visible_row_range.max) : (i += 1) {
        const index: usize = @intCast(i);
        const e = b.entries[index];
        _ = try s.setNext(.text_padding, s.top(.font_size));
        const selected = if (i + 1 == st.cursor[1]) flag.draw_background else 0;
        if (selected != 0) _ = try s.setNextTag("pop") else if (!e.is_dir) _ = try s.setNextTag("weak");
        const box = try s.buildBoxFromPrint(flag.draw_text | flag.clickable | flag.draw_hot_effects | selected, "{s}{s}##file_{d}_{d}", .{ e.name, if (e.is_dir) "/" else "", ctx.tab.id, i });
        const sig = s.signalFromBox(box);
        pressed = pressed or sig.pressed();
        if (sig.clicked()) chosen = index;
    }
    sl.end(s);
    // a press on a row focuses the panel, as one on a view does
    if (pressed) try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
    const index = chosen orelse return;
    const e = b.entries[index];
    if (e.is_dir) return b.enter(e.name);
    try fr.queue.push("open", .{ .string = try b.pathOf(s.buildArena(), e.name) });
}
