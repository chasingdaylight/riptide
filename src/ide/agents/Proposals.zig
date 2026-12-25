//! Claude Code's proposed edits (#465): each `openDiff` call that waits,
//! the file's text then against the text proposed, in the Git Diff tab's
//! lines, its hunks accepted or rejected one by one or all at once (#456).
//! Its tab is `proposal_view.zig`; writing and answering, `ide_diffs.zig`.

const std = @import("std");
const rstd = @import("rstd");
const project = @import("../../project/__root__.zig");

const Allocator = std.mem.Allocator;
const diff = rstd.text.diff;
const Line = project.git.diff.Line;
const Proposals = @This();

/// Lines of context around a hunk, as git's.
pub const context = 3;

pub const Choice = enum { open, accepted, rejected };

/// How a proposal ended: its text, for Claude Code to write, or the edit
/// rejected (also by `close_tab`, or its tab closed); `failed` where an open
/// file could not take it, with why.
pub const Outcome = union(enum) { saved: []const u8, rejected, failed: []const u8 };

pub const Proposal = struct {
    arena: std.heap.ArenaAllocator,
    /// The `tab_name` it was given, which `close_tab` names.
    name: []const u8,
    /// The waiting call's number, which `Mcp` keeps.
    serial: u64,
    /// The file Claude Code writes once accepted (`new_file_path`).
    path: []const u8,
    before: []const u8,
    after: []const u8,
    lines: []const Line,
    hunks: []Choice,
    /// Its tab, 0 before one is opened.
    tab: u64 = 0,
    /// The tab that was in front where its own opened, and the one that had
    /// the keyboard.
    over: u64 = 0,
    from: u64 = 0,
    outcome: ?Outcome = null,

    /// The text with the hunks accepted, in `arena`.
    pub fn accepted(self: *const Proposal, arena: Allocator) Allocator.Error![]const u8 {
        const take = try arena.alloc(bool, self.hunks.len);
        for (take, self.hunks) |*t, h| t.* = h == .accepted;
        return diff.apply(arena, self.before, self.after, context, take);
    }

    /// Whether every hunk was accepted or rejected.
    pub fn decided(self: *const Proposal) bool {
        for (self.hunks) |h| if (h == .open) return false;
        return true;
    }

    /// Whether any hunk was accepted.
    pub fn anyAccepted(self: *const Proposal) bool {
        for (self.hunks) |h| if (h == .accepted) return true;
        return false;
    }
};

gpa: Allocator,
list: std.ArrayList(*Proposal) = .empty,

pub fn init(gpa: Allocator) Proposals {
    return .{ .gpa = gpa };
}

pub fn deinit(self: *Proposals) void {
    for (self.list.items) |p| self.free(p);
    self.list.deinit(self.gpa);
}

fn free(self: *Proposals, p: *Proposal) void {
    p.arena.deinit();
    self.gpa.destroy(p);
}

/// A proposal of `after` for `path`, whose text is `before`, kept until
/// `remove`.
pub fn add(self: *Proposals, name: []const u8, serial: u64, path: []const u8, before: []const u8, after: []const u8) Allocator.Error!*Proposal {
    const p = try self.gpa.create(Proposal);
    errdefer self.gpa.destroy(p);
    p.* = .{ .arena = .init(self.gpa), .name = "", .serial = serial, .path = "", .before = "", .after = "", .lines = &.{}, .hunks = &.{} };
    errdefer p.arena.deinit();
    const a = p.arena.allocator();
    p.name = try a.dupe(u8, name);
    p.path = try a.dupe(u8, path);
    p.before = try a.dupe(u8, before);
    p.after = try a.dupe(u8, after);
    p.lines = try project.git.diff.parse(a, try diff.unified(a, before, after, context));
    var n: usize = 0;
    for (p.lines) |l| n += @intFromBool(l.kind == .hunk);
    p.hunks = try a.alloc(Choice, n);
    @memset(p.hunks, .open);
    try self.list.append(self.gpa, p);
    return p;
}

pub fn remove(self: *Proposals, p: *Proposal) void {
    for (self.list.items, 0..) |q, i| if (q == p) {
        _ = self.list.orderedRemove(i);
        break;
    };
    self.free(p);
}

/// The proposal not yet ended that was given `name`.
pub fn byName(self: *const Proposals, name: []const u8) ?*Proposal {
    for (self.list.items) |p| if (p.outcome == null and std.mem.eql(u8, p.name, name)) return p;
    return null;
}

/// The proposal of the waiting call `serial`.
pub fn bySerial(self: *const Proposals, serial: u64) ?*Proposal {
    for (self.list.items) |p| if (p.serial == serial) return p;
    return null;
}

/// The proposal shown in tab `tab`, not yet ended.
pub fn byTab(self: *const Proposals, tab: u64) ?*Proposal {
    for (self.list.items) |p| if (p.outcome == null and p.tab == tab) return p;
    return null;
}
