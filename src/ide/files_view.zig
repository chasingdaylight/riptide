//! The Files view: the working folder's folders and files, folders first;
//! a click on a folder goes into it (`..` goes back up), and a click on a
//! file opens it in a text tab.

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
        // the entries go with the arena; the new folder is kept
        var fresh: std.heap.ArenaAllocator = .init(self.arena.child_allocator);
        errdefer fresh.deinit();
        const dir = try fresh.allocator().dupe(u8, next);
        self.arena.deinit();
        self.* = .{ .arena = fresh, .dir = dir };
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

/// Builds the view: a row a folder or file.
pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const p = ctx.user orelse return;
    const fr: *Frame = @ptrCast(@alignCast(p));
    const b = &fr.browser;
    if (fr.io) |io| try b.load(io);
    _ = try s.push(.pref_height, s.em(2.2, 1));
    defer _ = s.pop(.pref_height);
    _ = try s.spacer(s.em(0.5, 1));
    if (b.failed) {
        _ = try s.setNext(.text_padding, s.top(.font_size));
        _ = try s.setNextTag("weak");
        _ = try ui.widgets.label(s, "This folder cannot be read.");
    }
    for (b.entries, 0..) |e, i| {
        _ = try s.setNext(.text_padding, s.top(.font_size));
        if (!e.is_dir) _ = try s.setNextTag("weak");
        const box = try s.buildBoxFromPrint(flag.draw_text | flag.clickable | flag.draw_hot_effects, "{s}{s}##file_{d}_{d}", .{ e.name, if (e.is_dir) "/" else "", ctx.tab.id, i });
        if (!s.signalFromBox(box).clicked()) continue;
        if (e.is_dir) {
            try b.enter(e.name);
            return;
        }
        try fr.queue.push("open", .{ .string = try b.pathOf(s.buildArena(), e.name) });
    }
}
