//! The question RIPTIDE asks the user before an agent's call changes the
//! debuggee or the project (#463; emanspeaks, 2026-12-23, #455), in its
//! own popup: one at a time, about the waiting call it names by its
//! serial; the calls after it wait their turn.
const std = @import("std");

const Allocator = std.mem.Allocator;
const Question = @This();

/// An answer; `more` where the question offers a third.
pub const Choice = enum { no, yes, more };

pub const Asked = struct {
    serial: u64,
    title: []u8,
    detail: []u8,
    /// The third answer's button; null for none.
    more: ?[]const u8 = null,
    answer: ?Choice = null,
};

asked: ?Asked = null,

pub fn deinit(self: *Question, gpa: Allocator) void {
    self.clear(gpa);
}

/// The user's answer about call `serial`: asked with `title` and `detail`
/// where nothing is asked; null until it is given, and while another
/// call's question is asked.
pub fn confirm(self: *Question, gpa: Allocator, serial: u64, title: []const u8, detail: []const u8) Allocator.Error!?bool {
    const got = try self.choose(gpa, serial, title, detail, null) orelse return null;
    return got != .no;
}

/// As `confirm`, with a third answer whose button says `more`, a constant.
pub fn choose(self: *Question, gpa: Allocator, serial: u64, title: []const u8, detail: []const u8, more: ?[]const u8) Allocator.Error!?Choice {
    if (self.asked) |q| {
        if (q.serial != serial) return null;
        const got = q.answer orelse return null;
        self.clear(gpa);
        return got;
    }
    const t = try gpa.dupe(u8, title);
    errdefer gpa.free(t);
    self.asked = .{ .serial = serial, .title = t, .detail = try gpa.dupe(u8, detail), .more = more };
    return null;
}

/// The question the popup shows, while it is not answered.
pub fn shown(self: *const Question) ?*const Asked {
    if (self.asked) |*q| if (q.answer == null) return q;
    return null;
}

/// The user's Yes or No.
pub fn answer(self: *Question, yes: bool) void {
    self.pick(if (yes) .yes else .no);
}

/// The user's answer.
pub fn pick(self: *Question, choice: Choice) void {
    if (self.asked) |*q| q.answer = choice;
}

/// The call the question is about, if one is asked.
pub fn about(self: *const Question) ?u64 {
    return if (self.asked) |q| q.serial else null;
}

/// The question withdrawn.
pub fn clear(self: *Question, gpa: Allocator) void {
    const q = self.asked orelse return;
    gpa.free(q.title);
    gpa.free(q.detail);
    self.asked = null;
}
