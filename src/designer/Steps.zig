//! The designer's undo tree (emanspeaks, 2026-12-22; #146, #413): a step
//! for each change the designer made to a form, tied by number to the step
//! it made in the undo tree of each of the form's files (rstd's
//! `text.History`). A step's number is its index in `steps` plus 1; 0 is
//! the form as it was opened. Where the designer is follows from the
//! files' texts: the newest step whose file steps all are in them.

const std = @import("std");
const text = @import("rstd").text;

const Allocator = std.mem.Allocator;

const Steps = @This();

/// The buffers of a form's files, by `Layout.Part`; Zig's header has none.
pub const Buffers = [2]?*text.Buffer;

pub const Step = struct {
    /// The designer's state it was made from.
    parent: u32,
    /// The child last made or undone from, which redo goes to; 0 for none.
    last_child: u32 = 0,
    /// The step it made in each file's history; 0 in a file it left alone.
    files: [2]u64,
    /// The controls selected before and after it, the primary last.
    before: []const usize,
    after: []const usize,
};

steps: std.ArrayList(Step) = .empty,
/// The opened form's child last made or undone from.
root_child: u32 = 0,
/// Each file's state when the form was opened.
opened: [2]u64 = .{ 0, 0 },

pub fn deinit(self: *Steps, gpa: Allocator) void {
    for (self.steps.items) |s| {
        gpa.free(s.before);
        gpa.free(s.after);
    }
    self.steps.deinit(gpa);
}

/// Step `n`, which is not 0.
pub fn get(self: *const Steps, n: u32) *Step {
    return &self.steps.items[n - 1];
}

pub fn lastChildOf(self: *const Steps, n: u32) u32 {
    return if (n == 0) self.root_child else self.get(n).last_child;
}

pub fn setLastChild(self: *Steps, n: u32, child: u32) void {
    if (n == 0) self.root_child = child else self.get(n).last_child = child;
}

/// Adds a step made from state `parent`, which redo from there goes to;
/// returns its number.
pub fn add(self: *Steps, gpa: Allocator, parent: u32, files: [2]u64, before: []const usize, after: []const usize) Allocator.Error!u32 {
    try self.steps.ensureUnusedCapacity(gpa, 1);
    const b = try gpa.dupe(usize, before);
    errdefer gpa.free(b);
    const a = try gpa.dupe(usize, after);
    self.steps.appendAssumeCapacity(.{ .parent = parent, .files = files, .before = b, .after = a });
    const n: u32 = @intCast(self.steps.items.len);
    self.setLastChild(parent, n);
    return n;
}

/// Whether every file step of step `n` is in its file's text: the text is
/// at that step or at one made from it.
pub fn holds(self: *const Steps, n: u32, buffers: Buffers) bool {
    for (self.get(n).files, buffers) |seq, buf| {
        if (seq == 0) continue;
        const b = buf orelse return false;
        if (!b.history.descends(b.history.currentId(), seq)) return false;
    }
    return true;
}

/// Where the designer is: the newest step the files' texts hold; 0 for none.
pub fn current(self: *const Steps, buffers: Buffers) u32 {
    var n: u32 = @intCast(self.steps.items.len);
    while (n > 0) : (n -= 1) if (self.holds(n, buffers)) return n;
    return 0;
}

/// The state step `n` left file `part` in: the step there of the nearest
/// step from `n` up that changed it, else the state it was opened at.
pub fn fileState(self: *const Steps, n: u32, part: usize) u64 {
    var s = n;
    while (s != 0) : (s = self.get(s).parent) {
        const seq = self.get(s).files[part];
        if (seq != 0) return seq;
    }
    return self.opened[part];
}

/// The step whose step in file `part` is `seq`, when it changed the other
/// file too; null for none.
pub fn linked(self: *const Steps, part: usize, seq: u64) ?u32 {
    if (seq == 0) return null;
    for (self.steps.items, 1..) |s, n| {
        if (s.files[part] == seq and s.files[1 - part] != 0) return @intCast(n);
    }
    return null;
}

/// Each state's parent, state `i + 1`'s at `i`, in `arena`, for drawing
/// the tree (rstd's `text.history_graph.rowsOf`).
pub fn parents(self: *const Steps, arena: Allocator) Allocator.Error![]u64 {
    const out = try arena.alloc(u64, self.steps.items.len);
    for (self.steps.items, out) |s, *p| p.* = s.parent;
    return out;
}
