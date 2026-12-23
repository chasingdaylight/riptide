//! A form tied to the text buffers of its files (emanspeaks, 2026-12-22;
//! #146, #221, #413): the designer's changes are written into them as the
//! writer's edits, as one step of each file's undo tree they change, which
//! the designer's own tree (`Steps.zig`) ties together; the form is read
//! from them again when their text changes otherwise.

const std = @import("std");
const text = @import("rstd").text;

const Form = @import("../form/Form.zig");
const Source = @import("../code/Source.zig");
const Steps = @import("Steps.zig");
const files = @import("../code/files.zig");
const read = @import("../code/read.zig");
const syntax = @import("../code/syntax.zig");

const Allocator = std.mem.Allocator;

const Link = @This();

language: syntax.Language,
buffers: Steps.Buffers,
/// Holds `base` and `broken`'s message.
arena: std.heap.ArenaAllocator,
/// The files' texts as last read or written, and the form they hold.
base: Source,
/// The buffers' versions `base` is of.
versions: [2]u64,
steps: Steps = .{},
/// Why the texts give no form, while they give none.
broken: ?read.Diagnostic = null,

/// The form in the texts of `buffers`; on `error.Unreadable`, `diagnostic`
/// says why.
pub fn init(gpa: Allocator, language: syntax.Language, buffers: Steps.Buffers, diagnostic: *read.Diagnostic) read.Error!Link {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    const base = try readFrom(arena.allocator(), language, buffers, diagnostic);
    var link: Link = .{ .language = language, .buffers = buffers, .arena = arena, .base = base, .versions = versionsOf(buffers) };
    for (buffers, &link.steps.opened) |buf, *at| if (buf) |b| {
        at.* = b.history.currentId();
    };
    return link;
}

pub fn deinit(self: *Link, gpa: Allocator) void {
    self.steps.deinit(gpa);
    self.arena.deinit();
}

/// Whether a text changed since the form was read or written.
pub fn changed(self: *const Link) bool {
    return !std.mem.eql(u64, &self.versions, &versionsOf(self.buffers));
}

/// Reads the form from the texts again; false when they give none, which
/// `broken` then says.
pub fn reread(self: *Link) Allocator.Error!bool {
    self.versions = versionsOf(self.buffers);
    var next: std.heap.ArenaAllocator = .init(self.arena.child_allocator);
    var diagnostic: read.Diagnostic = .{};
    const base = readFrom(next.allocator(), self.language, self.buffers, &diagnostic) catch |err| {
        defer next.deinit();
        switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Unreadable => {
                diagnostic.message = try self.arena.allocator().dupe(u8, diagnostic.message);
                self.broken = diagnostic;
                return false;
            },
        }
    };
    self.arena.deinit();
    self.arena = next;
    self.base = base;
    self.broken = null;
    return true;
}

/// Writes `form` into the files' texts, each text it changes in one step of
/// its history, and adds the designer's step, made from where the designer
/// is, with the selections `before` and `after`. Returns null, or why
/// nothing was written, in `arena`.
pub fn write(self: *Link, gpa: Allocator, arena: Allocator, form: *const Form, before: []const usize, after: []const usize) Allocator.Error!?[]const u8 {
    if (self.broken != null) return "The change was not made: the form's files give no form. Undo, or mend their text.";
    if (self.changed()) return "The change was not made: the form's text changed since it was read.";
    const clash = if (self.language == .c) form.cClash(self.base.cNames()) else null;
    if (form.problem() orelse if (clash) |c| Form.Problem{ .c_clash = c } else null) |problem| {
        return try arena.print("The change was not made: {f}.", .{problem});
    }
    var next: std.heap.ArenaAllocator = .init(self.arena.child_allocator);
    errdefer next.deinit();
    const written = files.update(next.allocator(), &self.base, form) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CommentInTheWay => {
            next.deinit();
            return "The change was not made: a comment stands between two names, rows or menu items written on one line, or beside a menu item moved into such a list; put each on a line of its own.";
        },
        error.Unwritable => {
            next.deinit();
            return "The change was not made: what RIPTIDE would write does not read back as the form. This is a bug of RIPTIDE.";
        },
    };
    const parent = self.steps.current(self.buffers);
    var made: [2]u64 = .{ 0, 0 };
    for (self.buffers, self.base.texts, written.texts, &made) |buf, old, new, *seq| {
        const b = buf orelse continue;
        if (std.mem.eql(u8, old, new)) continue;
        b.closeStep();
        b.edit(&.{difference(old, new)}, null, b.primary, .other) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            // the range is in the text, which is `old`
            error.RangeOutsideText, error.RangesOverlap => std.debug.panic("a form's text is not what was read: {t}", .{err}),
        };
        b.closeStep();
        seq.* = b.history.currentId();
    }
    self.arena.deinit();
    self.arena = next;
    self.base = written;
    self.versions = versionsOf(self.buffers);
    if (made[0] != 0 or made[1] != 0) _ = try self.steps.add(gpa, parent, made, before, after);
    return null;
}

/// Undoes the designer's step: each file it changed goes back to the state
/// its step there was made from. Returns the step, or null for none.
pub fn undo(self: *Link) Allocator.Error!?u32 {
    const n = self.steps.current(self.buffers);
    if (n == 0) return null;
    const s = self.steps.get(n);
    for (s.files, self.buffers) |seq, buf| if (seq != 0) if (buf) |b| {
        _ = try b.goTo(b.history.parentOf(seq));
    };
    self.steps.setLastChild(s.parent, n);
    return n;
}

/// Makes again the designer's step redo goes to: each file it changed goes
/// to its step there. Returns the step, or null for none.
pub fn redo(self: *Link) Allocator.Error!?u32 {
    const n = self.steps.lastChildOf(self.steps.current(self.buffers));
    if (n == 0) return null;
    for (self.steps.get(n).files, self.buffers) |seq, buf| if (seq != 0) if (buf) |b| {
        _ = try b.goTo(seq);
    };
    return n;
}

/// Takes each file to the state the designer's step `n` left it in, and
/// makes redo go down to `n`.
pub fn goTo(self: *Link, n: u32) Allocator.Error!void {
    for (self.buffers, 0..) |buf, part| if (buf) |b| {
        _ = try b.goTo(self.steps.fileState(n, part));
    };
    var s = n;
    while (s != 0) : (s = self.steps.get(s).parent) self.steps.setLastChild(self.steps.get(s).parent, s);
}

/// A step of the other file to go to with an undo or redo of file `part`.
pub const Partner = struct { part: usize, to: u64 };

/// When the step an undo or a redo of file `part` takes is one half of a
/// designer step that changed both files, the other file's state to go to
/// with it: before the other half for an undo while the other text holds
/// it, the other half for a redo from the state it was made from.
pub fn partner(self: *const Link, part: usize, which: enum { undo, redo }) ?Partner {
    const b = self.buffers[part] orelse return null;
    const other = 1 - part;
    const o = self.buffers[other] orelse return null;
    const h = &b.history;
    const oh = &o.history;
    switch (which) {
        .undo => {
            const n = self.steps.linked(part, h.currentId()) orelse return null;
            const seq = self.steps.get(n).files[other];
            if (!oh.descends(oh.currentId(), seq)) return null;
            return .{ .part = other, .to = oh.parentOf(seq) };
        },
        .redo => {
            const n = self.steps.linked(part, h.lastChildOf(h.currentId())) orelse return null;
            const seq = self.steps.get(n).files[other];
            if (oh.currentId() != oh.parentOf(seq)) return null;
            return .{ .part = other, .to = seq };
        },
    }
}

fn versionsOf(buffers: Steps.Buffers) [2]u64 {
    var out: [2]u64 = .{ 0, 0 };
    for (buffers, &out) |buf, *v| if (buf) |b| {
        v.* = b.version;
    };
    return out;
}

fn readFrom(arena: Allocator, language: syntax.Language, buffers: Steps.Buffers, diagnostic: *read.Diagnostic) read.Error!Source {
    var texts: [2][]const u8 = .{ "", "" };
    for (buffers, &texts) |buf, *t| if (buf) |b| {
        t.* = try b.slice(arena, .{ .min = 0, .max = b.len() });
    };
    return read.read(arena, language, texts, diagnostic);
}

/// The one replacement that makes `old` into `new`: what lies between the
/// bytes both begin and end with.
fn difference(old: []const u8, new: []const u8) text.Replacement {
    const most = @min(old.len, new.len);
    var start: usize = 0;
    while (start < most and old[start] == new[start]) start += 1;
    var tail: usize = 0;
    while (tail < most - start and old[old.len - 1 - tail] == new[new.len - 1 - tail]) tail += 1;
    return .{ .range = .{ .min = start, .max = old.len - tail }, .text = new[start .. new.len - tail] };
}
