//! A form being designed, with its files: the session that edits it, the
//! files it was read from and is saved to, the kind of control the next
//! click adds, and tab-order mode. Nothing here knows of a window; what
//! keeps a form from opening or saving is said in words.

const std = @import("std");

const Form = @import("../form/Form.zig");
const Session = @import("Session.zig");
const Source = @import("../code/Source.zig");
const files = @import("../code/files.zig");
const kinds = @import("../form/kinds.zig");
const page_question = @import("page_question.zig");
const read = @import("../code/read.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;

const Design = @This();

gpa: Allocator,
session: Session,
/// Holds `where` and `base`
file_arena: std.heap.ArenaAllocator,
/// null until the form has files
where: ?files.Paths,
/// The files as last read or written, which the next save edits; null
/// while the form is new and its files are written anew
base: ?Source,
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

pub const form_files = "NAME.form.zig, or NAME.form.c with NAME.form.h";

pub const new_form: Form = .{ .title = "Form1" };

/// A new, empty form, with no files until `moveTo`.
pub fn initNew(gpa: Allocator) Allocator.Error!Design {
    return .{ .gpa = gpa, .session = try .init(gpa, &new_form), .file_arena = .init(gpa), .where = null, .base = null };
}

/// A design, or why the file at `file` gave none.
pub const Opened = union(enum) {
    design: Design,
    /// Allocated with the allocator `open` was given
    failed: []u8,
};

/// The form in the files of `file`, or a new form when its file is not
/// there yet; its first save writes the files.
pub fn open(gpa: Allocator, io: Io, file: []const u8) Allocator.Error!Opened {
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
    const exists = if (Io.Dir.cwd().access(io, where.paths[0], .{})) true else |_| false;
    if (!exists) {
        var session: Session = try .init(gpa, &new_form);
        errdefer session.deinit();
        session.c_names = try namesOf(arena, &where, null);
        return .{ .design = .{ .gpa = gpa, .session = session, .file_arena = arena_state, .where = where, .base = null } };
    }
    var diagnostic: read.Diagnostic = .{};
    const source = files.load(arena, io, Io.Dir.cwd(), &where, &diagnostic) catch |err| {
        const at = where.paths[@backingInt(diagnostic.part)];
        const message = switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.CannotRead => try gpa.print("{s} could not be read: {s}", .{ at, diagnostic.message }),
            error.Unreadable => try gpa.print("{s}, line {d}: {s}. The file was left as it is.", .{ at, diagnostic.line, diagnostic.message }),
        };
        arena_state.deinit();
        return .{ .failed = message };
    };
    var session: Session = try .init(gpa, &source.form);
    session.c_names = try namesOf(arena, &where, &source);
    return .{ .design = .{ .gpa = gpa, .session = session, .file_arena = arena_state, .where = where, .base = source } };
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

/// Makes `file` the form's file, which the next save writes anew.
/// Returns null, or why `file` cannot be one, in `arena`.
pub fn moveTo(self: *Design, file: []const u8, arena: Allocator) Allocator.Error!?[]const u8 {
    var state: std.heap.ArenaAllocator = .init(self.gpa);
    errdefer state.deinit();
    const where = files.paths(state.allocator(), file) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.NotAFormFile => {
            state.deinit();
            return try arena.print("{s} is no name of a form's file: " ++ form_files ++ ".", .{file});
        },
    };
    self.session.c_names = try namesOf(state.allocator(), &where, null);
    self.file_arena.deinit();
    self.file_arena = state;
    self.where = where;
    self.base = null;
    return null;
}

/// Writes the form into its files, editing only what changed. Returns
/// null once it is saved, or why it was not, in `arena`.
pub fn save(self: *Design, io: Io, arena: Allocator) Allocator.Error!?[]const u8 {
    const old_where = if (self.where) |*w| w else return try arena.dupe(u8, "The form has no file yet.");
    var state: std.heap.ArenaAllocator = .init(self.gpa);
    defer state.deinit();
    const a = state.allocator();
    const where = try copyPaths(a, old_where);
    const form = self.session.current();
    const base = if (self.base) |*b| b.* else try files.new(a, &where);
    const clash = if (where.language == .c) form.cClash(base.cNames()) else null;
    const found = form.problem() orelse if (clash) |c| Form.Problem{ .c_clash = c } else null;
    if (found) |problem| return try arena.print("The form was not saved: {f}.", .{problem});
    const written = files.update(a, &base, &form) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.CommentInTheWay => try arena.print("The form was not saved: a comment stands between two names, rows or menu items of {s} written on one line, or beside a menu item moved into such a list; put each on a line of its own.", .{where.paths[0]}),
        error.Unwritable => try arena.print("The form was not saved: what RIPTIDE would write into {s} does not read back as the form. This is a bug of RIPTIDE; the file was left as it is.", .{where.paths[0]}),
    };
    files.store(io, Io.Dir.cwd(), &where, &written, if (self.base) |*b| b else null) catch |err| {
        return try arena.print("{s} could not be written: {t}", .{ where.paths[0], err });
    };
    // the arena now holds the files as they are
    self.file_arena.deinit();
    self.file_arena = state;
    state = .init(self.gpa);
    self.where = where;
    self.base = written;
    self.session.c_names = try namesOf(self.file_arena.allocator(), &where, &written);
    self.session.markSaved();
    return null;
}

/// C: what the form's controls and handlers may not be named, by the files
/// read or, without them, the ones the template would write; null for Zig
fn namesOf(arena: Allocator, where: *const files.Paths, base: ?*const Source) Allocator.Error!?Form.CNames {
    if (where.language != .c) return null;
    if (base) |b| return b.cNames();
    const fresh = try files.new(arena, where);
    return fresh.cNames();
}

fn copyPaths(arena: Allocator, where: *const files.Paths) Allocator.Error!files.Paths {
    var copy = where.*;
    for (&copy.paths) |*p| p.* = try arena.dupe(u8, p.*);
    copy.stem = try arena.dupe(u8, where.stem);
    copy.name = try arena.dupe(u8, where.name);
    return copy;
}
