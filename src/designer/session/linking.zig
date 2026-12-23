//! A session tied to its files' text buffers (`Link.zig`): its changes go
//! into their texts, its undo and redo walk the designer's tree, and the
//! form is read again when the texts change otherwise.

const std = @import("std");

const Link = @import("../Link.zig");
const Session = @import("../Session.zig");
const Steps = @import("../Steps.zig");
const read = @import("../../code/read.zig");
const syntax = @import("../../code/syntax.zig");

const Allocator = std.mem.Allocator;

/// A session, or why the texts give no form.
pub const Tied = union(enum) {
    session: Session,
    failed: read.Diagnostic,
};

/// A session on the form in the texts of `buffers`, tied to them. A failure's
/// message is in `arena`.
pub fn initTied(gpa: Allocator, arena: Allocator, language: syntax.Language, buffers: Steps.Buffers) Allocator.Error!Tied {
    var diagnostic: read.Diagnostic = .{};
    var link = Link.init(gpa, language, buffers, &diagnostic) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Unreadable => {
            diagnostic.message = try arena.dupe(u8, diagnostic.message);
            return .{ .failed = diagnostic };
        },
    };
    errdefer link.deinit(gpa);
    var session: Session = try .init(gpa, &link.base.form);
    session.link = link;
    takeNames(&session);
    return .{ .session = session };
}

/// Whether the form's files have changes not saved.
pub fn dirty(session: *const Session) bool {
    const link = if (session.link) |*l| l else return false;
    for (link.buffers) |buf| if (buf) |b| if (b.isModified()) return true;
    return false;
}

/// Reads the form again from its files' texts when they changed but by
/// the designer; returns whether they did. Nothing is read while a step
/// is open. A text that gives no form leaves the form as it was, and
/// `Link.broken` says why.
pub fn sync(session: *Session) Allocator.Error!bool {
    if (session.open > 0) return false;
    const link = if (session.link) |*l| l else return false;
    if (!link.changed()) return false;
    if (try link.reread()) {
        try session.reload(&link.base.form);
        takeNames(session);
    }
    return true;
}

/// Writes the session's change into its files; returns null, or why it
/// was not made, in the session's arena.
pub fn write(session: *Session) Allocator.Error!?[]const u8 {
    const link = if (session.link) |*l| l else return null;
    const form = session.current();
    const why = try link.write(session.gpa, session.arena.allocator(), &form, session.before.items, session.selection.items.items);
    takeNames(session);
    return why;
}

pub fn canUndo(session: *const Session) bool {
    const link = if (session.link) |*l| l else return false;
    return session.open == 0 and link.steps.current(link.buffers) != 0;
}

pub fn canRedo(session: *const Session) bool {
    const link = if (session.link) |*l| l else return false;
    return session.open == 0 and link.steps.lastChildOf(link.steps.current(link.buffers)) != 0;
}

/// Takes the form back to before the designer's step it is at, in each of
/// its files. Returns false when there is none, or while a step is open.
pub fn undo(session: *Session) Allocator.Error!bool {
    if (session.open > 0) return false;
    const link = if (session.link) |*l| l else return false;
    const n = try link.undo() orelse return false;
    _ = try sync(session);
    try session.select(link.steps.get(n).before);
    return true;
}

/// Makes again the designer's step last undone from where it is. Returns
/// false when there is none, or while a step is open.
pub fn redo(session: *Session) Allocator.Error!bool {
    if (session.open > 0) return false;
    const link = if (session.link) |*l| l else return false;
    const n = try link.redo() orelse return false;
    _ = try sync(session);
    try session.select(link.steps.get(n).after);
    return true;
}

/// Takes the form's files to the states the designer's step `n` left them
/// in (0: as the form was opened).
pub fn goToStep(session: *Session, n: u32) Allocator.Error!void {
    if (session.open > 0) return;
    const link = if (session.link) |*l| l else return;
    if (n > link.steps.steps.items.len) return;
    try link.goTo(n);
    _ = try sync(session);
    try session.select(if (n == 0) &.{} else link.steps.get(n).after);
}

/// C: the names the files declare, which the form's may not be.
fn takeNames(session: *Session) void {
    const link = if (session.link) |*l| l else return;
    if (link.language == .c) session.c_names = link.base.cNames();
}
