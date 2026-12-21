//! The state of RIPTIDE's window: the form being edited, its file, and the
//! windows that show it. There is one, `app`, since there is one window.

const std = @import("std");

const Form = @import("../form/Form.zig");
const form_file = @import("../form/file.zig");
const loading = @import("../form/load.zig");
const codegen = @import("../codegen/__root__.zig");
const kinds = @import("../form/kinds.zig");
const Session = @import("../designer/Session.zig");
const win32 = @import("../win32/api.zig");

const App = @This();

pub var app: App = undefined;

gpa: std.mem.Allocator,
io: std.Io,
session: Session,
/// The form's file, allocated with `gpa`; null until the form is saved
path: ?[]u8 = null,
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

pub const new_form: Form = .{ .name = "Form1", .title = "Form1" };

/// A length of the form in the window's pixels
pub fn scale(self: *const App, value: i32) c_int {
    return win32.MulDiv(value, @intCast(self.dpi), 96);
}

/// A length in the window's pixels as the form counts it
pub fn unscale(self: *const App, pixels: i32) i32 {
    return win32.MulDiv(pixels, 96, @intCast(self.dpi));
}

/// Shows `message` in a box over the window
pub fn alert(self: *const App, message: []const u8) void {
    const text = self.wide(message) catch return;
    defer self.gpa.free(text);
    _ = win32.MessageBoxW(self.frame, text, win32.L("RIPTIDE"), win32.MB_OK | win32.MB_ICONERROR);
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
    var buf: [1024]u16 = undefined;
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
    const title = self.gpa.print("{s}{s} - RIPTIDE", .{ name, if (self.session.dirty) "*" else "" }) catch return;
    defer self.gpa.free(title);
    self.setText(self.frame, title);
}

/// Replaces the form being edited with the one in the file at `path`.
/// Returns false, after saying why, when the file holds no usable form.
pub fn open(self: *App, path: []const u8) error{OutOfMemory}!bool {
    var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
    defer arena_state.deinit();
    var problems: std.Io.Writer.Allocating = .init(arena_state.allocator());
    const form = loading.load(arena_state.allocator(), self.gpa, self.io, std.Io.Dir.cwd(), path, &problems.writer) catch |err| switch (err) {
        error.InvalidForm => {
            self.alert(problems.written());
            return false;
        },
        error.OutOfMemory, error.WriteFailed => return error.OutOfMemory,
    };
    const session: Session = try .init(self.gpa, &form);
    const owned = try self.gpa.dupe(u8, path);
    self.session.deinit();
    self.session = session;
    if (self.path) |old| self.gpa.free(old);
    self.path = owned;
    return true;
}

/// Replaces the form being edited with a new, empty one
pub fn reset(self: *App) error{OutOfMemory}!void {
    const session: Session = try .init(self.gpa, &new_form);
    self.session.deinit();
    self.session = session;
    if (self.path) |old| self.gpa.free(old);
    self.path = null;
}

/// Writes the form to its file, and again each generated file found beside it.
/// The form must have a path. Returns false, after saying why, when it could not.
pub fn save(self: *App) error{OutOfMemory}!bool {
    // zwanzig-disable-next-line optional-unwrap -- the caller asked for a path first
    const path = self.path.?;
    var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const form = self.session.current();
    var text: std.Io.Writer.Allocating = .init(arena);
    form_file.write(&form, &text.writer) catch return error.OutOfMemory;
    const cwd = std.Io.Dir.cwd();
    cwd.writeFile(self.io, .{ .sub_path = path, .data = text.written() }) catch |err| {
        self.alertFmt("{s} could not be written: {t}", .{ path, err });
        return false;
    };
    self.session.dirty = false;
    for ([_]codegen.Language{ .c, .zig }) |language| {
        if (try self.hasGenerated(arena, language)) _ = try self.generate(language);
    }
    return true;
}

fn hasGenerated(self: *App, arena: std.mem.Allocator, language: codegen.Language) error{OutOfMemory}!bool {
    // zwanzig-disable-next-line optional-unwrap -- only called for a saved form
    const path = self.path.?;
    const dir = std.Io.Dir.path.dirname(path) orelse ".";
    const suffix: []const u8 = switch (language) {
        .c => ".gen.c",
        .zig => ".gen.zig",
    };
    const name = try arena.print("{s}{s}", .{ form_file.stem(path), suffix });
    const file_path = try std.Io.Dir.path.join(arena, &.{ dir, name });
    std.Io.Dir.cwd().access(self.io, file_path, .{}) catch return false;
    return true;
}

/// Writes the form as code in `language` beside its file. The form must
/// have a path. Returns false, after saying why, when it could not.
pub fn generate(self: *App, language: codegen.Language) error{OutOfMemory}!bool {
    // zwanzig-disable-next-line optional-unwrap -- the caller asked for a path first
    const path = self.path.?;
    var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const form = self.session.current();
    if (form.problem()) |problem| {
        self.alertFmt("No code was written: {f}.", .{problem});
        return false;
    }
    const dir = std.Io.Dir.path.dirname(path) orelse ".";
    for (try codegen.generate(arena, &form, path, language)) |file| {
        const file_path = try std.Io.Dir.path.join(arena, &.{ dir, file.name });
        std.Io.Dir.cwd().writeFile(self.io, .{ .sub_path = file_path, .data = file.text }) catch |err| {
            self.alertFmt("{s} could not be written: {t}", .{ file_path, err });
            return false;
        };
    }
    return true;
}
