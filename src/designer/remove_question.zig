//! What the designer asks before it deletes or cuts a group box that has
//! controls in it: whether they go with it (emanspeaks, 2026-12-25; #755).
//! It is about the controls selected as it is asked, and says so anew each
//! time its words are made.

const std = @import("std");

const Form = @import("../form/Form.zig");
const Session = @import("Session.zig");

const Allocator = std.mem.Allocator;

pub const Question = enum { delete, cut };

/// How many controls lie in the selected group boxes and would not go by
/// themselves, being selected too or on a page of a tab control that goes
pub fn count(gpa: Allocator, session: *const Session) Allocator.Error!usize {
    const all = try session.doomed(gpa, .with);
    defer gpa.free(all);
    const alone = try session.doomed(gpa, .stay);
    defer gpa.free(alone);
    return all.len - alone.len;
}

/// The question in words, in `arena`; null when it is about nothing any more
pub fn words(arena: Allocator, session: *const Session, q: Question) Allocator.Error!?[]const u8 {
    const n = try count(arena, session);
    if (n == 0) return null;
    const verb = switch (q) {
        .delete => "Delete",
        .cut => "Cut",
    };
    const controls = session.controls.items;
    var box: ?*const Form.Control = null;
    var boxes: usize = 0;
    for (session.selection.items.items) |i| {
        if (controls[i].kind != .groupbox) continue;
        box = &controls[i];
        boxes += 1;
    }
    const what = if (n == 1) "control" else try arena.print("{d} controls", .{n});
    if (boxes == 1) if (box) |b| return try arena.print("{s} the {s} in {s} with it?", .{ verb, what, b.name });
    return try arena.print("{s} the {s} in the group boxes with them?", .{ verb, what });
}
