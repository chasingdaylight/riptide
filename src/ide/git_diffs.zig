//! The diffs the Git Diff tabs show (#343), each read by git while its tab
//! is shown, and again when the project is marked stale; one entry per
//! tab's expression (`GROUP:PATH`, or `staged:PATH|FROM` for a rename),
//! let go once no tab shows it.

const std = @import("std");
const file_tabs = @import("file_tabs.zig");
const project_mod = @import("../project/__root__.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Query = project_mod.git.Query;
const panels = ui.panels;
const diff = project_mod.git.diff;
const status = project_mod.git.status;

pub const view_name = "git_diff";

pub const State = enum { reading, read, failed, no_git };

pub const Entry = struct {
    key: []u8,
    file: status.File,
    query: ?Query = null,
    arena: std.heap.ArenaAllocator,
    state: State = .reading,
    lines: []const diff.Line = &.{},
    message: []const u8 = "",
    /// The project's `stales` when last read; null before.
    stales: ?u64 = null,
    wanted: bool = true,
    reads: u64 = 0,

    fn deinit(self: *Entry, gpa: Allocator) void {
        if (self.query) |*q| q.deinit();
        self.arena.deinit();
        gpa.free(self.key);
        gpa.destroy(self);
    }
};

pub const Diffs = struct {
    gpa: Allocator,
    list: std.ArrayList(*Entry) = .empty,

    pub fn init(gpa: Allocator) Diffs {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *Diffs) void {
        for (self.list.items) |e| e.deinit(self.gpa);
        self.list.deinit(self.gpa);
    }

    /// The entry of the tab expression `key`, made if there is none; null
    /// for an expression that names no file.
    pub fn get(self: *Diffs, key: []const u8) Allocator.Error!?*Entry {
        for (self.list.items) |e| if (std.mem.eql(u8, e.key, key)) {
            e.wanted = true;
            return e;
        };
        const e = try self.gpa.create(Entry);
        errdefer self.gpa.destroy(e);
        e.* = .{ .key = try self.gpa.dupe(u8, key), .file = undefined, .arena = .init(self.gpa) };
        errdefer self.gpa.free(e.key);
        e.file = fileOf(e.key) orelse {
            e.arena.deinit();
            self.gpa.free(e.key);
            self.gpa.destroy(e);
            return null;
        };
        try self.list.append(self.gpa, e);
        return e;
    }
};

/// The tab expression of `f`'s diff, in `arena`.
pub fn keyOf(arena: Allocator, f: status.File) Allocator.Error![]const u8 {
    if (f.from.len != 0) return arena.print("{t}:{s}|{s}", .{ f.group, f.path, f.from });
    return arena.print("{t}:{s}", .{ f.group, f.path });
}

/// The file a tab expression names; its strings point into `key`.
pub fn fileOf(key: []const u8) ?status.File {
    const colon = std.mem.findScalar(u8, key, ':') orelse return null;
    const group = std.meta.stringToEnum(status.Group, key[0..colon]) orelse return null;
    const rest = key[colon + 1 ..];
    if (rest.len == 0) return null;
    const bar = std.mem.findScalar(u8, rest, '|');
    const path = if (bar) |b| rest[0..b] else rest;
    const from = if (bar) |b| rest[b + 1 ..] else "";
    const change: status.Change = switch (group) {
        .conflicted => .unmerged,
        .untracked => .untracked,
        .staged, .changed => if (from.len != 0) .renamed else .modified,
    };
    return .{ .group = group, .change = change, .path = path, .from = from };
}

/// Shows the diff of `f` in its tab, opened beside the text tabs if none
/// shows it.
pub fn open(fr: *Frame, arena: Allocator, f: status.File) Allocator.Error!void {
    const key = try keyOf(arena, f);
    var it: ?*panels.Panel = fr.tree.root;
    while (it) |p| : (it = p.nextPre(fr.tree.root)) for (p.tabs.items) |t| {
        if (std.mem.eql(u8, t.view, view_name) and std.mem.eql(u8, t.expr, key)) {
            fr.tree.focusTab(p, t);
            fr.tree.focusPanel(p);
            return;
        }
    };
    const panel = file_tabs.textPanel(fr);
    const tab = try fr.tree.openTab(panel, view_name);
    try fr.tree.setTabExpr(tab, key);
    fr.tree.focusPanel(panel);
}

/// Reads the diffs whose tabs are shown, where due, and takes those read;
/// lets go of those no tab showed since the last call.
pub fn poll(fr: *Frame) Allocator.Error!void {
    const d = &fr.git_diffs;
    const io = fr.io orelse return;
    const p = if (fr.projects.current) |*p| p else return;
    const top = fr.git.top.items;
    var i: usize = 0;
    while (i < d.list.items.len) {
        const e = d.list.items[i];
        if (e.query) |*q| {
            if (try q.poll()) |outcome| try take(e, outcome);
        } else if (!e.wanted) {
            e.deinit(d.gpa);
            _ = d.list.orderedRemove(i);
            continue;
        } else if (top.len != 0 and (e.stales == null or e.stales != p.stales) and e.state != .no_git) {
            e.stales = p.stales;
            var a: std.heap.ArenaAllocator = .init(d.gpa);
            defer a.deinit();
            e.query = Query.start(d.gpa, io, top, try diff.args(a.allocator(), e.file), fr.projects.process_options) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => blk: {
                    e.state = .failed;
                    e.message = "no thread could be started for git";
                    break :blk null;
                },
            };
            if (e.query) |*q| q.differs_ok = e.file.group == .untracked;
        }
        e.wanted = false;
        i += 1;
    }
}

fn take(e: *Entry, outcome: Query.Outcome) Allocator.Error!void {
    defer {
        if (e.query) |*q| q.deinit();
        e.query = null;
    }
    _ = e.arena.reset(.retain_capacity);
    const a = e.arena.allocator();
    e.lines = &.{};
    e.message = "";
    switch (outcome) {
        .no_git => e.state = .no_git,
        .failed => |msg| {
            e.state = .failed;
            e.message = try a.dupe(u8, std.mem.trim(u8, msg, " \r\n"));
        },
        .done => |out| {
            e.lines = try diff.parse(a, try a.dupe(u8, out));
            e.state = .read;
            e.reads += 1;
        },
    }
}
