//! The state of RIPTIDE's window: the form being edited, its file, and the
//! windows that show it. There is one, `app`, since there is one window.

const std = @import("std");

const Form = @import("../form/Form.zig");
const Source = @import("../code/Source.zig");
const files = @import("../code/files.zig");
const read = @import("../code/read.zig");
const kinds = @import("../form/kinds.zig");
const Session = @import("../designer/Session.zig");
const geometry = @import("../designer/geometry.zig");
const win32 = @import("rstd").win32.everything;

const App = @This();

pub var app: App = undefined;

const form_files = "NAME.form.zig, or NAME.form.c with NAME.form.h";

gpa: std.mem.Allocator,
io: std.Io,
session: Session,
/// The file the form was opened from or saved to, allocated with `gpa`;
/// null until the form has one
path: ?[]u8 = null,
/// Holds `where` and `base`
file_arena: std.heap.ArenaAllocator,
/// The form's files; null until the form has them
where: ?files.Paths = null,
/// The form's files as last read or written, which the next save edits;
/// null when it writes them anew
base: ?Source = null,
/// The kind of control the next click on the form adds
tool: ?kinds.Kind = null,
instance: ?win32.HINSTANCE = null,
frame: ?win32.HWND = null,
toolbox: ?win32.HWND = null,
surface: ?win32.HWND = null,
/// The form's client area on the surface, parent of the controls shown
host: ?win32.HWND = null,
properties: ?win32.HWND = null,
font: ?win32.HFONT = null,
dpi: c_uint = 96,

pub const new_form: Form = .{ .title = "Form1" };

/// A length of the form in the window's pixels
pub fn scale(self: *const App, value: i32) c_int {
    return geometry.scale(value, self.dpi);
}

/// A length in the window's pixels as the form counts it
pub fn unscale(self: *const App, pixels: i32) i32 {
    return win32.MulDiv(pixels, 96, @intCast(self.dpi));
}

/// Shows `message` in a box over the window
pub fn alert(self: *const App, message: []const u8) void {
    const text = self.wide(message) catch return;
    defer self.gpa.free(text);
    _ = win32.MessageBoxW(self.frame, text, win32.L("RIPTIDE"), win32.MB_ICONERROR);
}

pub fn alertFmt(self: *const App, comptime fmt: []const u8, args: anytype) void {
    const message = self.gpa.print(fmt, args) catch return;
    defer self.gpa.free(message);
    self.alert(message);
}

/// `text` as Windows takes it, allocated with `gpa`; text that is not UTF-8 gives an empty string
pub fn wide(self: *const App, text: []const u8) error{OutOfMemory}![:0]u16 {
    return std.unicode.utf8ToUtf16LeAllocZ(self.gpa, text) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.InvalidUtf8 => self.gpa.dupeSentinel(u16, &.{}, 0),
    };
}

/// Sets a window's text from UTF-8
pub fn setText(self: *const App, hwnd: ?win32.HWND, text: []const u8) void {
    const converted = self.wide(text) catch return;
    defer self.gpa.free(converted);
    _ = win32.SetWindowTextW(hwnd, converted);
}

/// A window's text as UTF-8, allocated with `gpa`
pub fn getText(self: *const App, hwnd: ?win32.HWND) error{OutOfMemory}![]u8 {
    var buf: [1024:0]u16 = undefined;
    const len: usize = @intCast(win32.GetWindowTextW(hwnd, &buf, buf.len));
    return std.unicode.utf16LeToUtf8Alloc(self.gpa, buf[0..len]) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        // an unpaired surrogate: no text a form can hold
        else => self.gpa.dupe(u8, ""),
    };
}

/// The frame's title: the form's file, with a star while it has unsaved changes
pub fn showTitle(self: *const App) void {
    const name = if (self.path) |p| std.Io.Dir.path.basename(p) else "new form";
    const title = self.gpa.print("{s}{s} - RIPTIDE", .{ name, if (self.session.dirty()) "*" else "" }) catch return;
    defer self.gpa.free(title);
    self.setText(self.frame, title);
}

/// Replaces the form being edited with the one in the file at `path`.
/// Returns false, after saying why, when the file holds no form the designer reads.
pub fn open(self: *App, path: []const u8) error{OutOfMemory}!bool {
    var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
    errdefer arena_state.deinit();
    const arena = arena_state.allocator();
    const where = files.paths(arena, path) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.NotAFormFile => {
            arena_state.deinit();
            self.alertFmt("{s} is not a form's file: " ++ form_files ++ ".", .{path});
            return false;
        },
    };
    var diagnostic: read.Diagnostic = .{};
    const source = files.load(arena, self.io, std.Io.Dir.cwd(), &where, &diagnostic) catch |err| {
        const at = where.paths[@backingInt(diagnostic.part)];
        switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.CannotRead => self.alertFmt("{s} could not be read: {s}", .{ at, diagnostic.message }),
            error.Unreadable => self.alertFmt("{s}, line {d}: {s}\n\nThe file was left as it is.", .{ at, diagnostic.line, diagnostic.message }),
        }
        arena_state.deinit();
        return false;
    };
    const session: Session = try .init(self.gpa, &source.form);
    const owned = try self.gpa.dupe(u8, path);
    self.session.deinit();
    self.session = session;
    self.replaceFile(arena_state, where, source, owned);
    return true;
}

/// Replaces the form being edited with a new, empty one
pub fn reset(self: *App) error{OutOfMemory}!void {
    const session: Session = try .init(self.gpa, &new_form);
    self.session.deinit();
    self.session = session;
    self.forget();
}

/// Lets go of the form's files: the next save asks where
fn forget(self: *App) void {
    self.file_arena.deinit();
    self.file_arena = .init(self.gpa);
    self.where = null;
    self.base = null;
    if (self.path) |old| self.gpa.free(old);
    self.path = null;
}

fn replaceFile(self: *App, arena: std.heap.ArenaAllocator, where: files.Paths, base: ?Source, path: []u8) void {
    self.file_arena.deinit();
    self.file_arena = arena;
    self.where = where;
    self.base = base;
    if (self.path) |old| self.gpa.free(old);
    self.path = path;
}

/// Makes `path` the form's file, which the next save writes anew.
/// Returns false, after saying why, when it is no name of a form's file.
pub fn saveTo(self: *App, path: []const u8) error{OutOfMemory}!bool {
    var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
    errdefer arena_state.deinit();
    const where = files.paths(arena_state.allocator(), path) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.NotAFormFile => {
            arena_state.deinit();
            self.alertFmt("{s} is no name of a form's file: " ++ form_files ++ ".", .{path});
            return false;
        },
    };
    const owned = try self.gpa.dupe(u8, path);
    self.replaceFile(arena_state, where, null, owned);
    return true;
}

/// Writes the form into its files, editing only what changed. The form
/// must have a file (`open` or `saveTo`). Returns false, after saying why,
/// when it could not.
pub fn save(self: *App) error{OutOfMemory}!bool {
    // zwanzig-disable-next-line optional-unwrap -- the caller gave the form a file first
    const old_where = &self.where.?;
    var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const where = try copyPaths(arena, old_where);
    const form = self.session.current();
    const clash = if (where.language == .c) form.cClash() else null;
    const found = form.problem() orelse if (clash) |c| Form.Problem{ .c_clash = c } else null;
    if (found) |problem| {
        self.alertFmt("The form was not saved: {f}.", .{problem});
        return false;
    }
    const base = if (self.base) |*b| b.* else try files.new(arena, &where);
    const written = files.update(arena, &base, &form) catch |err| {
        switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.CommentInTheWay => self.alertFmt("The form was not saved: a comment stands between two names or rows of {s} written on one line; put each on a line of its own.", .{where.paths[0]}),
            error.Unwritable => self.alertFmt("The form was not saved: what RIPTIDE would write into {s} does not read back as the form. This is a bug of RIPTIDE; the file was left as it is.", .{where.paths[0]}),
        }
        return false;
    };
    files.store(self.io, std.Io.Dir.cwd(), &where, &written, if (self.base) |*b| b else null) catch |err| {
        self.alertFmt("{s} could not be written: {t}", .{ where.paths[0], err });
        return false;
    };
    // the arena now holds the files as they are
    const owned = arena_state;
    arena_state = .init(self.gpa);
    const path = try self.gpa.dupe(u8, self.path orelse where.paths[0]);
    self.replaceFile(owned, where, written, path);
    self.session.markSaved();
    return true;
}

fn copyPaths(arena: std.mem.Allocator, where: *const files.Paths) error{OutOfMemory}!files.Paths {
    var copy = where.*;
    for (&copy.paths) |*p| p.* = try arena.dupe(u8, p.*);
    copy.stem = try arena.dupe(u8, where.stem);
    copy.name = try arena.dupe(u8, where.name);
    return copy;
}
