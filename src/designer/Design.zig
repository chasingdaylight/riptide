//! A form being designed, with its files: the session that edits it, tied
//! to the text buffers of the files it was read from, the kind of control
//! the next click adds, and tab-order mode. Nothing here knows of a window
//! or of the files on disk, which the window reads and saves; what keeps a
//! form from opening is said in words.

const std = @import("std");

const Form = @import("../form/Form.zig");
const Session = @import("Session.zig");
const Steps = @import("Steps.zig");
const files = @import("../code/files.zig");
const kinds = @import("../form/kinds.zig");
const page_question = @import("page_question.zig");
const remove_question = @import("remove_question.zig");

const Allocator = std.mem.Allocator;

const Design = @This();

gpa: Allocator,
session: Session,
/// Holds `where`
file_arena: std.heap.ArenaAllocator,
/// null until the form has files
where: ?files.Paths,
/// The kind of control the next click on the form adds
tool: ?kinds.Kind = null,
/// Tab-order mode (`tab_order_mode.zig`): on, and how many places of the
/// tab order are given in this round
tab_order: bool = false,
tab_next: usize = 0,
/// Counts the changes made to the form or its selection by anything but
/// its surface, which shows them when the count is not what it saw
changes: u64 = 0,
/// Set by the surface while the mouse moves or sizes controls or draws a
/// band; commands on the selection wait until it is done
busy: bool = false,
/// Set by the surface when the mouse pressed on it, for its view to take
/// the keyboard
pressed: bool = false,
/// Set by the surface at a double click, for the handler of the selected
/// control's event to be opened
handler_asked: bool = false,
/// Set by the preview command, for the window to show the form's preview
preview_asked: bool = false,
/// What to ask about a tab control that came over controls, until it is
/// answered (`page_question.zig`)
pages_asked: ?page_question.Question = null,
/// What to ask before the selected controls go, a group box with controls in
/// it among them, until it is answered (`remove_question.zig`)
remove_asked: ?remove_question.Question = null,

pub const form_files = "NAME.form.zig, or NAME.form.c with NAME.form.h";

pub const new_form: Form = .{ .title = "Form1" };

/// A new, empty form, with no files, whose changes cannot be undone.
pub fn initNew(gpa: Allocator) Allocator.Error!Design {
    return .{ .gpa = gpa, .session = try .init(gpa, &new_form), .file_arena = .init(gpa), .where = null };
}

/// A design, or why the file at `file` gave none.
pub const Opened = union(enum) {
    design: Design,
    /// Allocated with the allocator `open` was given
    failed: []u8,
};

/// The form whose file is `file`, in the texts of its files' buffers
/// `buffers` (`Layout.Part`'s order), which must stay while it does.
pub fn open(gpa: Allocator, file: []const u8, buffers: Steps.Buffers) Allocator.Error!Opened {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena_state.deinit();
    const arena = arena_state.allocator();
    const where = files.paths(arena, file) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.NotAFormFile => {
            arena_state.deinit();
            return .{ .failed = try gpa.print("{s} is not a form's file: " ++ form_files ++ ".", .{file}) };
        },
    };
    switch (try Session.initTied(gpa, arena, where.language, buffers)) {
        .session => |session| return .{ .design = .{ .gpa = gpa, .session = session, .file_arena = arena_state, .where = where } },
        .failed => |why| {
            defer arena_state.deinit();
            return .{ .failed = try gpa.print("{s}, line {d}: {s}.", .{ where.paths[@backingInt(why.part)], why.line, why.message }) };
        },
    }
}

pub fn deinit(self: *Design) void {
    if (self.pages_asked) |q| q.deinit(self.gpa);
    self.session.deinit();
    self.file_arena.deinit();
}

/// Whether `file` is one of the form's files.
pub fn hasFile(self: *const Design, file: []const u8) bool {
    const where = self.where orelse return false;
    for (where.paths) |p| if (p.len != 0 and std.mem.eql(u8, p, file)) return true;
    return false;
}

/// The file a tab shows the form by, its source file; empty without one.
pub fn sourcePath(self: *const Design) []const u8 {
    return if (self.where) |w| w.paths[0] else "";
}

/// Notes a change made by anything but the surface, for it to show.
pub fn changed(self: *Design) void {
    self.changes +%= 1;
}

/// After a change that added or moved the selected controls, asks whether
/// the controls a tab control among them came over go onto its page;
/// `before` is the form's controls before the change.
pub fn askPages(self: *Design, before: []const Form.Control) Allocator.Error!void {
    const q = try page_question.after(self.gpa, &self.session, before) orelse return;
    if (self.pages_asked) |old| old.deinit(self.gpa);
    self.pages_asked = q;
}

/// The question `askPages` asks in words, in `arena`; null when none is asked.
pub fn pagesQuestion(self: *const Design, arena: Allocator) Allocator.Error!?[]const u8 {
    const q = if (self.pages_asked) |*q| q else return null;
    return page_question.words(arena, &self.session, q);
}

/// Answers the question `askPages` asked: with `yes`, the controls go onto the page.
pub fn answerPages(self: *Design, yes: bool) Allocator.Error!void {
    const q = self.pages_asked orelse return;
    self.pages_asked = null;
    defer q.deinit(self.gpa);
    if (yes) try page_question.accept(&self.session, &q);
    self.changed();
}

/// Before the selected controls are deleted or cut: asks what becomes of the
/// controls in their group boxes, if any would stay. Returns whether it asks.
pub fn askRemove(self: *Design, q: remove_question.Question) Allocator.Error!bool {
    if (try remove_question.count(self.gpa, &self.session) == 0) return false;
    self.remove_asked = q;
    return true;
}

/// Whether the form waits for an answer
pub fn asking(self: *const Design) bool {
    return self.pages_asked != null or self.remove_asked != null;
}

/// Whether the form's files have changes not saved.
pub fn dirty(self: *const Design) bool {
    return self.session.dirty();
}

/// Reads the form again when its files' texts changed (`Session.sync`),
/// for the surface to show it; not while the mouse works on it.
pub fn sync(self: *Design) Allocator.Error!void {
    if (self.busy) return;
    if (try self.session.sync()) self.changed();
}

/// Why the files' texts give no form, in `arena`; null while they give one.
pub fn broken(self: *const Design, arena: Allocator) Allocator.Error!?[]const u8 {
    const link = if (self.session.link) |*l| l else return null;
    const why = link.broken orelse return null;
    const where = self.where orelse return why.message;
    return try arena.print("{s}, line {d}: {s}. Mend the text, or undo.", .{ where.paths[@backingInt(why.part)], why.line, why.message });
}

/// Makes `file` the form's file: returns the texts of its files, the form
/// written anew into the template for their names, in `arena`, which the
/// window puts in buffers for `tie`; or why `file` cannot be the form's.
pub fn moveTo(self: *Design, file: []const u8, arena: Allocator) Allocator.Error!union(enum) { texts: [2][]const u8, why: []const u8 } {
    var state: std.heap.ArenaAllocator = .init(self.gpa);
    errdefer state.deinit();
    const where = files.paths(state.allocator(), file) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.NotAFormFile => {
            state.deinit();
            return .{ .why = try arena.print("{s} is no name of a form's file: " ++ form_files ++ ".", .{file}) };
        },
    };
    const fresh = try files.new(arena, &where);
    const form = self.session.current();
    const clash = if (where.language == .c) form.cClash(fresh.cNames()) else null;
    const found = form.problem() orelse if (clash) |c| Form.Problem{ .c_clash = c } else null;
    if (found) |problem| {
        state.deinit();
        return .{ .why = try arena.print("The form was not saved: {f}.", .{problem}) };
    }
    const written = files.update(arena, &fresh, &form) catch |err| {
        state.deinit();
        return switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            error.CommentInTheWay, error.Unwritable => .{ .why = try arena.print("The form was not saved: what RIPTIDE would write into {s} does not read back as the form. This is a bug of RIPTIDE.", .{where.paths[0]}) },
        };
    };
    self.file_arena.deinit();
    self.file_arena = state;
    self.where = where;
    return .{ .texts = written.texts };
}

/// Ties the form to the buffers `buffers` of its files after `moveTo`, its
/// history starting anew there.
pub fn tie(self: *Design, buffers: Steps.Buffers) Allocator.Error!?[]const u8 {
    const where = self.where orelse return "The form has no file yet.";
    var arena: std.heap.ArenaAllocator = .init(self.gpa);
    defer arena.deinit();
    switch (try Session.initTied(self.gpa, arena.allocator(), where.language, buffers)) {
        .session => |session| {
            self.session.deinit();
            self.session = session;
            self.changed();
            return null;
        },
        // the texts were written from the form, and read back
        .failed => |why| std.debug.panic("a form written anew does not read: {s}", .{why.message}),
    }
}
