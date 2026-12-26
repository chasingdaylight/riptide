//! What was looked for and gone to as plain data (#787): Find in Files with
//! its results, the places for going back and forward, the times of the
//! tests, and the files as they were when the first agent started.

const std = @import("std");
const agents = @import("../agents/__root__.zig");
const documents = @import("../documents.zig");
const find_in_files = @import("../find_in_files.zig");
const history = @import("../history.zig");
const tests_view = @import("../tests_view.zig");
const own = @import("own.zig").own;

const Allocator = std.mem.Allocator;

/// `find_in_files.Find`.
pub const Find = struct {
    needle: []const u8 = "",
    replacement: ?[]const u8 = null,
    include: []const u8 = "",
    exclude: []const u8 = "",
    options: @FieldType(find_in_files.Find, "options") = .{},
    files: []const find_in_files.File = &.{},
    count: usize = 0,
    searched: bool = false,

    pub fn take(f: *const find_in_files.Find) Find {
        return .{
            .needle = f.needle.items,
            .replacement = if (f.replacement) |r| r.items else null,
            .include = f.include.items,
            .exclude = f.exclude.items,
            .options = f.options,
            .files = f.files,
            .count = f.count,
            .searched = f.searched,
        };
    }

    pub fn put(self: *const Find, f: *find_in_files.Find) Allocator.Error!void {
        try f.set(&f.needle, self.needle);
        try f.set(&f.include, self.include);
        try f.set(&f.exclude, self.exclude);
        if (self.replacement) |r| {
            f.replacement = .empty;
            if (f.replacement) |*to| try f.set(to, r);
        }
        f.options = self.options;
        f.files = try own(f.arena.allocator(), self.files);
        f.count = self.count;
        f.searched = self.searched;
    }
};

/// `history.History`.
pub const Places = struct {
    list: []const history.Place = &.{},
    index: usize = 0,

    pub fn take(h: *const history.History) Places {
        return .{ .list = h.places.items, .index = h.index };
    }

    pub fn put(self: *const Places, h: *history.History) Allocator.Error!void {
        const list = self.list[0..@min(self.list.len, history.max_places)];
        try h.places.ensureUnusedCapacity(h.gpa, list.len);
        for (list) |p| h.places.appendAssumeCapacity(.{ .path = try h.gpa.dupe(u8, p.path), .line = p.line, .column = p.column });
        h.index = @min(self.index, list.len -| 1);
    }
};

/// `tests_view.History`.
pub const Tests = struct {
    times: []const Time = &.{},
    seen: u64 = 0,
    selected: ?tests_view.Row = null,
    selected_run: u64 = 0,

    /// A test's time by its key there.
    pub const Time = struct { key: []const u8 = "", ns: u64 = 0 };

    pub fn take(arena: Allocator, h: *const tests_view.History) Allocator.Error!Tests {
        const times = try arena.alloc(Time, h.times.count());
        var it = h.times.iterator();
        for (times) |*t| {
            const e = it.next() orelse break;
            t.* = .{ .key = e.key_ptr.*, .ns = e.value_ptr.* };
        }
        std.mem.sort(Time, times, {}, before);
        return .{ .times = times, .seen = h.seen, .selected = h.selected, .selected_run = h.selected_run };
    }

    fn before(_: void, a: Time, b: Time) bool {
        return std.mem.lessThan(u8, a.key, b.key);
    }

    pub fn put(self: *const Tests, h: *tests_view.History) Allocator.Error!void {
        for (self.times) |t| {
            const gop = try h.times.getOrPut(h.gpa, t.key);
            if (!gop.found_existing) gop.key_ptr.* = h.gpa.dupe(u8, t.key) catch |err| {
                h.times.removeByPtr(gop.key_ptr);
                return err;
            };
            gop.value_ptr.* = t.ns;
        }
        h.seen = self.seen;
        h.selected = self.selected;
        h.selected_run = self.selected_run;
    }
};

/// `agents.Changes`: the files at the start; what differs is looked for again.
pub const Changes = struct {
    root: []const u8 = "",
    started: bool = false,
    bases: []const agents.Changes.Base = &.{},

    pub fn take(c: *const agents.Changes) Changes {
        return .{ .root = c.root, .started = c.started, .bases = c.bases.items };
    }

    pub fn put(self: *const Changes, c: *agents.Changes) Allocator.Error!void {
        const a = c.arena.allocator();
        c.root = try a.dupe(u8, self.root);
        for (self.bases) |b| {
            const path = try a.dupe(u8, b.path);
            try c.index.put(a, path, c.bases.items.len);
            try c.bases.append(a, .{ .path = path, .text = try a.dupe(u8, b.text), .stamp = b.stamp });
        }
        c.started = self.started;
    }
};
