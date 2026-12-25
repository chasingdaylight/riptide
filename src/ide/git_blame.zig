//! Blame in a text tab's gutter (#344): Toggle Blame (`toggle_blame`)
//! sets the tab's own `show_blame`; while it is on, the file's text as it
//! is now is given to `git blame --porcelain --contents -`, again when it
//! changes and when the project is marked stale, and each line shows its
//! commit's short hash, author and date before its number, in a color by
//! its age among the file's commits; lines not committed show nothing.

const std = @import("std");
const project_mod = @import("../project/__root__.zig");
const ui = @import("../ui/__root__.zig");
const Document = @import("documents.zig").Document;
const Frame = @import("Frame.zig");
const settings_text = @import("settings_text.zig");

const Allocator = std.mem.Allocator;
const Query = project_mod.git.Query;
const blame = project_mod.git.blame;
const epoch = std.time.epoch;
const Annotation = ui.editor.Annotation;
const Spec = ui.commands.Spec;
const Tab = ui.panels.Tab;

pub const setting = "show_blame";

pub const specs = [_]Spec{
    .{ .name = "toggle_blame", .display_name = "Toggle Blame", .description = "Shows or hides, in the text tab's gutter, the commit, author and date that last changed each line, from git.", .search_tags = "git,blame,annotate,author,history" },
};

/// Whether `tab` shows blame: no unless its setting is 1.
pub fn shown(tab: *const Tab) bool {
    return settings_text.flag(tab.setting(setting) orelse "") orelse false;
}

/// A file's blame; its notes kept until it is read again.
const Entry = struct {
    path: []u8,
    query: ?Query = null,
    arena: std.heap.ArenaAllocator,
    notes: []const Annotation = &.{},
    /// The text's version and the project's `stales` blamed last.
    version: ?u64 = null,
    stales: u64 = 0,
    wanted: bool = true,
    reads: u64 = 0,
    /// Why there is none: git's message, or that there is no git.
    message: []const u8 = "",

    fn deinit(self: *Entry, gpa: Allocator) void {
        if (self.query) |*q| q.deinit();
        self.arena.deinit();
        gpa.free(self.path);
        gpa.destroy(self);
    }
};

pub const Blames = struct {
    gpa: Allocator,
    list: std.ArrayList(*Entry) = .empty,

    pub fn init(gpa: Allocator) Blames {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *Blames) void {
        for (self.list.items) |e| e.deinit(self.gpa);
        self.list.deinit(self.gpa);
    }

    fn get(self: *Blames, path: []const u8) Allocator.Error!*Entry {
        for (self.list.items) |e| if (std.mem.eql(u8, e.path, path)) {
            e.wanted = true;
            return e;
        };
        const e = try self.gpa.create(Entry);
        errdefer self.gpa.destroy(e);
        e.* = .{ .path = try self.gpa.dupe(u8, path), .arena = .init(self.gpa) };
        errdefer self.gpa.free(e.path);
        try self.list.append(self.gpa, e);
        return e;
    }

    /// How many times the blame of `path` was read; 0 for none.
    pub fn reads(self: *const Blames, path: []const u8) u64 {
        for (self.list.items) |e| if (std.mem.eql(u8, e.path, path)) return e.reads;
        return 0;
    }
};

/// Turns blame on or off in the text tab `tab`.
pub fn toggle(fr: *Frame, tab: u64) Allocator.Error!void {
    const t = fr.textTab(tab) orelse return fr.setStatus("Blame is shown in a text tab");
    try fr.tree.setTabSetting(t, setting, if (shown(t)) "0" else "1");
}

/// The notes of `doc`'s lines while its tab shows blame, as last read;
/// asks for them to be read where they are due.
pub fn notes(fr: *Frame, doc: *const Document) Allocator.Error![]const Annotation {
    fr.git.wanted = true;
    const e = try fr.git_blames.get(doc.path);
    return e.notes;
}

/// Starts the blames that are due, takes those read, and lets go of those
/// no tab showed since the last call.
pub fn poll(fr: *Frame, arena: Allocator) Allocator.Error!void {
    const b = &fr.git_blames;
    const io = fr.io orelse return;
    const p = if (fr.projects.current) |*p| p else return;
    const top = fr.git.top.items;
    var i: usize = 0;
    while (i < b.list.items.len) {
        const e = b.list.items[i];
        if (e.query == null and !e.wanted) {
            e.deinit(b.gpa);
            _ = b.list.orderedRemove(i);
            continue;
        }
        i += 1;
        const wanted = e.wanted;
        e.wanted = false;
        if (e.query) |*q| {
            if (try q.poll()) |outcome| try take(e, outcome);
            continue;
        }
        if (!wanted or top.len == 0) continue;
        const doc = fr.documents.find(e.path) orelse continue;
        if (e.version == doc.buf.version and e.stales == p.stales) continue;
        e.version = doc.buf.version;
        e.stales = p.stales;
        const abs = try fr.projects.absolute(arena, io, e.path);
        const rel = relative(arena, top, abs) orelse {
            e.message = "the file is outside the repository";
            continue;
        };
        const contents = try doc.buf.slice(arena, .{ .min = 0, .max = doc.buf.len() });
        e.query = Query.startFed(b.gpa, io, top, try blame.args(arena, rel), contents, fr.projects.process_options) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => null,
        };
    }
}

/// `abs` from the repository's folder `top`, with forward slashes, in
/// `arena`; null where it is not inside it.
fn relative(arena: Allocator, top: []const u8, abs: []const u8) ?[]const u8 {
    if (abs.len <= top.len + 1 or !std.ascii.eqlIgnoreCase(abs[0..top.len], top)) return null;
    if (abs[top.len] != '\\' and abs[top.len] != '/') return null;
    const rel = arena.dupe(u8, abs[top.len + 1 ..]) catch return null;
    for (rel) |*c| if (c.* == '\\') {
        c.* = '/';
    };
    return rel;
}

fn take(e: *Entry, outcome: Query.Outcome) Allocator.Error!void {
    defer {
        if (e.query) |*q| q.deinit();
        e.query = null;
    }
    switch (outcome) {
        .no_git => e.message = "no git was found on PATH",
        // a file git does not track has no blame
        .failed => {
            _ = e.arena.reset(.retain_capacity);
            e.notes = &.{};
            e.message = "git could not blame the file";
        },
        .done => |out| {
            _ = e.arena.reset(.retain_capacity);
            const a = e.arena.allocator();
            e.notes = &.{};
            const read = blame.parse(a, try a.dupe(u8, out)) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.Malformed => {
                    e.message = "git's blame could not be read";
                    return;
                },
            };
            e.notes = try notesOf(a, read);
            e.message = "";
            e.reads += 1;
        },
    }
}

/// Each line's note: `HASH AUTHOR DATE`, the newest third of the file's
/// span of times in `neutral`, the oldest third in `weak`.
fn notesOf(arena: Allocator, b: blame.Blame) Allocator.Error![]const Annotation {
    const out = try arena.alloc(Annotation, b.lines.len);
    const span: f64 = @floatFromInt(@max(1, b.newest - b.oldest));
    for (b.lines, out) |l, *n| {
        const c = l orelse {
            n.* = .{};
            continue;
        };
        const day = (epoch.EpochSeconds{ .secs = @intCast(@max(0, c.time)) }).getEpochDay();
        const yd = day.calculateYearDay();
        const md = yd.calculateMonthDay();
        const author = c.author[0..@min(c.author.len, 16)];
        const age: f64 = @as(f64, @floatFromInt(b.newest - c.time)) / span;
        n.* = .{
            .text = try arena.print("{s} {s: <16} {d}-{d:0>2}-{d:0>2}", .{ c.hash[0..@min(c.hash.len, 7)], author, yd.year, md.month.numeric(), md.day_index + 1 }),
            .tag = if (age < 1.0 / 3.0) "neutral" else if (age > 2.0 / 3.0) "weak" else "",
        };
    }
    return out;
}
