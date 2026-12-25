//! A form's design surface in a window: the surface, which scrolls, the
//! form's client area on it with the form's controls as real Win32
//! controls, the marks over them, and what the mouse is doing there. One
//! per form shown, its windows children of the window that shows it; the
//! form and its files are the design's (`src/designer/Design.zig`).

const std = @import("std");

const Design = @import("../designer/Design.zig");
const controls = @import("controls.zig");
const geometry = @import("../designer/geometry.zig");
const line = @import("table.zig");
const scrolling = @import("../designer/scroll.zig");
const MarkWindows = @import("marks.zig").Windows;
const ScrollState = @import("scroll.zig").State;
const SizingState = @import("sizing.zig").State;
const surface_file = @import("surface.zig");
const win32 = @import("rstd").win32.everything;

const Allocator = std.mem.Allocator;

const Host = @This();

gpa: Allocator,
design: *Design,
instance: ?win32.HINSTANCE,
/// The window the surface is a child of
parent: win32.HWND,
surface: ?win32.HWND = null,
/// The form's client area on the surface, the parent of the controls shown
client: ?win32.HWND = null,
font: ?win32.HFONT = null,
dpi: c_uint = 96,
/// One window per control of the session, in its order
children: std.ArrayList(controls.Child) = .empty,
/// A hash of the order the children were last stacked in
stacked: u64 = 0,
marks: MarkWindows = .{},
scroll: ScrollState = .{},
sizing: SizingState = .{},
drag: ?surface_file.Drag = null,
band: ?surface_file.Band = null,
/// The design's count of changes the surface last showed
seen: u64 = 0,
procedures: *const line.Procedures,
/// Where the surface is placed in its parent
placed: win32.RECT = .{ .left = 0, .top = 0, .right = 0, .bottom = 0 },
/// What its region leaves out, in the parent's coordinates
cuts: [2]win32.RECT = undefined,
cuts_len: usize = 0,

/// A surface for `design` in `parent`, hidden until placed. The windows'
/// classes must be registered (`surface.register`).
pub fn create(gpa: Allocator, instance: ?win32.HINSTANCE, parent: win32.HWND, design: *Design, procedures: *const line.Procedures) Allocator.Error!*Host {
    const h = try gpa.create(Host);
    h.* = .{ .gpa = gpa, .design = design, .instance = instance, .parent = parent, .procedures = procedures };
    h.dpi = win32.GetDpiForWindow(parent);
    h.font = makeFont(h.dpi);
    surface_file.create(h);
    h.seen = design.changes;
    try surface_file.rebuild(h);
    return h;
}

/// The surface changed the form or its selection, or the tool: the
/// interface's next frame shows it.
pub fn changed(self: *const Host) void {
    _ = win32.InvalidateRect(self.parent, null, 0);
}

/// Follows a change of the window's DPI: the controls take a font for it,
/// and the form, its controls, the marks and the scrolling its scale.
pub fn rescale(self: *Host, dpi: c_uint) Allocator.Error!void {
    if (dpi == 0 or dpi == self.dpi) return;
    surface_file.finish(self);
    const font = makeFont(dpi);
    for (self.children.items) |child| if (child.window) |w| {
        _ = win32.SendMessageW(w, win32.WM_SETFONT, @intFromPtr(font), 1);
    };
    if (self.font) |f| _ = win32.DeleteObject(f);
    self.font = font;
    self.scroll.x = scrolling.rescaled(self.scroll.x, self.dpi, dpi);
    self.scroll.y = scrolling.rescaled(self.scroll.y, self.dpi, dpi);
    self.dpi = dpi;
    try surface_file.rebuild(self);
}

/// The font of the form's controls and of the marks at `dpi`
pub fn makeFont(dpi: c_uint) ?win32.HFONT {
    return win32.CreateFontW(-win32.MulDiv(9, @intCast(dpi), 72), 0, 0, 0, 400, 0, 0, 0, @backingInt(win32.DEFAULT_CHARSET), 0, 0, @backingInt(win32.CLEARTYPE_QUALITY), 0, win32.L("Segoe UI"));
}

/// Destroys the windows and frees the host.
pub fn destroy(self: *Host) void {
    surface_file.finish(self);
    controls.release(self);
    if (self.surface) |s| _ = win32.DestroyWindow(s);
    controls.deinit(self);
    if (self.font) |f| _ = win32.DeleteObject(f);
    self.gpa.destroy(self);
}

/// The host a window of the surface belongs to, which it was made with
/// (`lpCreateParams`); null before `WM_NCCREATE`.
pub fn fromWindow(hwnd: win32.HWND, message: u32, lparam: win32.LPARAM) ?*Host {
    if (message == win32.WM_NCCREATE) {
        const cs: *const win32.CREATESTRUCTW = @ptrFromInt(@as(usize, @bitCast(lparam)));
        _ = win32.SetWindowLongPtrW(hwnd, win32.GWLP_USERDATA, @bitCast(@intFromPtr(cs.lpCreateParams)));
    }
    const v: usize = @bitCast(win32.GetWindowLongPtrW(hwnd, win32.GWLP_USERDATA));
    return if (v == 0) null else @ptrFromInt(v);
}

/// A length of the form in the window's pixels
pub fn scale(self: *const Host, value: i32) c_int {
    return geometry.scale(value, self.dpi);
}

/// A length in the window's pixels as the form counts it
pub fn unscale(self: *const Host, pixels: i32) i32 {
    return win32.MulDiv(pixels, 96, @intCast(self.dpi));
}

/// Shows `message` in a box over the window
pub fn alert(self: *const Host, message: []const u8) void {
    const text = self.wide(message) catch return;
    defer self.gpa.free(text);
    _ = win32.MessageBoxW(self.parent, text, win32.L("RIPTIDE"), win32.MB_ICONERROR);
}

/// `text` as Windows takes it, allocated with `gpa`; text that is not UTF-8 gives an empty string
pub fn wide(self: *const Host, text: []const u8) error{OutOfMemory}![:0]u16 {
    return widen(self.gpa, text);
}

/// As `wide`, with any allocator
pub fn widen(gpa: Allocator, text: []const u8) error{OutOfMemory}![:0]u16 {
    return std.unicode.utf8ToUtf16LeAllocZ(gpa, text) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.InvalidUtf8 => gpa.dupeSentinel(u16, &.{}, 0),
    };
}
