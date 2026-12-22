//! The state of the designer's window of native controls: the form being
//! edited with its files, and the windows that show it. There is one,
//! `app`, since there is one window.

const std = @import("std");

const Design = @import("../designer/Design.zig");
const Host = @import("Host.zig");
const geometry = @import("../designer/geometry.zig");
const win32 = @import("rstd").win32.everything;

const App = @This();

pub var app: App = undefined;

gpa: std.mem.Allocator,
io: std.Io,
design: Design,
instance: ?win32.HINSTANCE = null,
frame: ?win32.HWND = null,
toolbox: ?win32.HWND = null,
/// The design surface; made with the frame
host: ?*Host = null,
properties: ?win32.HWND = null,
font: ?win32.HFONT = null,
dpi: c_uint = 96,

/// A length of the form in the window's pixels
pub fn scale(self: *const App, value: i32) c_int {
    return geometry.scale(value, self.dpi);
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
    const file = self.design.sourcePath();
    const name = if (file.len != 0) std.Io.Dir.path.basename(file) else "new form";
    const title = self.gpa.print("{s}{s} - RIPTIDE", .{ name, if (self.design.session.dirty()) "*" else "" }) catch return;
    defer self.gpa.free(title);
    self.setText(self.frame, title);
}

/// Replaces the form being edited with the one in the file at `path`.
/// Returns false, after saying why, when the file holds no form the designer reads.
pub fn open(self: *App, path: []const u8) error{OutOfMemory}!bool {
    switch (try Design.open(self.gpa, self.io, path)) {
        .design => |d| {
            self.replace(d);
            return true;
        },
        .failed => |message| {
            defer self.gpa.free(message);
            self.alert(message);
            return false;
        },
    }
}

/// Replaces the form being edited with a new, empty one
pub fn reset(self: *App) error{OutOfMemory}!void {
    self.replace(try .initNew(self.gpa));
}

fn replace(self: *App, d: Design) void {
    self.design.deinit();
    self.design = d;
    // the surface shows the form from its start
    if (self.host) |h| h.seen = d.changes -% 1;
}

/// Makes `path` the form's file, which the next save writes anew.
/// Returns false, after saying why, when it is no name of a form's file.
pub fn saveTo(self: *App, path: []const u8) error{OutOfMemory}!bool {
    const message = try self.design.moveTo(path, self.gpa) orelse return true;
    defer self.gpa.free(message);
    self.alert(message);
    return false;
}

/// Writes the form into its files, editing only what changed. The form
/// must have a file (`open` or `saveTo`). Returns false, after saying why,
/// when it could not.
pub fn save(self: *App) error{OutOfMemory}!bool {
    const message = try self.design.save(self.io, self.gpa) orelse return true;
    defer self.gpa.free(message);
    self.alert(message);
    return false;
}
