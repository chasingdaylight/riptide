//! The design surface: the form drawn as a window, with its controls as
//! real Win32 controls that the mouse selects, moves and sizes

const std = @import("std");

const App = @import("App.zig");
const Form = @import("../form/Form.zig");
const Session = @import("../designer/Session.zig");
const arrange = @import("../designer/arrange.zig");
const controls = @import("controls.zig");
const geometry = @import("../designer/geometry.zig");
const kinds = @import("../form/kinds.zig");
const marks = @import("marks.zig");
const order = @import("../designer/order.zig");
const properties = @import("properties.zig");
const scroll = @import("scroll.zig");
const sizing = @import("sizing.zig");
const taborder = @import("taborder.zig");
const win32 = @import("rstd").win32.everything;

const L = win32.L;
const app = &App.app;

const surface_class = L("RiptideSurface");
const host_class = L("RiptideFormHost");

// where the form's window is drawn on the surface, and its title bar's height
const margin = 24;
const caption = 30;

/// A control being dragged: where it and the mouse were at the start
const Drag = struct { index: usize, part: geometry.Part, start: geometry.Rect, x: i32, y: i32 };

/// A rubber band drawn from empty form: where it began and where the mouse
/// is, and whether what was selected stays (Shift or Ctrl held)
const Band = struct {
    x: i32,
    y: i32,
    to_x: i32,
    to_y: i32,
    keep: bool,

    fn rect(b: Band) geometry.Rect {
        return geometry.span(b.x, b.y, b.to_x, b.to_y);
    }
};

var drag: ?Drag = null;
var band: ?Band = null;

pub fn register(instance: ?win32.HINSTANCE) void {
    // for the surface's buffer
    _ = win32.BufferedPaintInit();
    _ = win32.RegisterClassExW(&std.mem.zeroInit(win32.WNDCLASSEXW, .{
        .cbSize = @sizeOf(win32.WNDCLASSEXW),
        .lpfnWndProc = surfaceProc,
        .hInstance = instance,
        .hCursor = win32.LoadCursorW(null, win32.IDC_ARROW),
        .lpszClassName = surface_class,
    }));
    _ = win32.RegisterClassExW(&std.mem.zeroInit(win32.WNDCLASSEXW, .{
        .cbSize = @sizeOf(win32.WNDCLASSEXW),
        .lpfnWndProc = hostProc,
        .hInstance = instance,
        // none: the host sets the cursor as the mouse moves
        .hCursor = null,
        .lpszClassName = host_class,
    }));
    marks.register(instance);
}

/// Lets go of what the surface holds once the window is closed
pub fn deinit() void {
    controls.deinit();
    _ = win32.BufferedPaintUnInit();
}

/// Makes the surface and the form on it, as children of the frame
pub fn create(parent: ?win32.HWND) void {
    app.surface = win32.CreateWindowExW(win32.WS_EX_CLIENTEDGE, surface_class, null, .{ .CHILD = 1, .VISIBLE = 1, .CLIPCHILDREN = 1, .HSCROLL = 1, .VSCROLL = 1 }, 0, 0, 0, 0, parent, null, app.instance, null);
    app.host = win32.CreateWindowExW(.{}, host_class, null, .{ .CHILD = 1, .VISIBLE = 1, .CLIPCHILDREN = 1 }, 0, 0, 0, 0, app.surface, null, app.instance, null);
    marks.create();
}

/// Shows the form as the session has it now: its size, title and controls
pub fn rebuild() error{OutOfMemory}!void {
    place();
    try controls.sync();
    invalidate();
}

// puts the form's window where the surface, scrolled, shows it, and sets
// the scroll bars for its size
fn place() void {
    const form = &app.session.form;
    // the form's window with its title bar and the handles that size it, and a margin around
    const across = app.scale(margin + form.width + geometry.handle + margin);
    const down = app.scale(margin + caption + form.height + geometry.handle + margin);
    _ = scroll.update(across, down);
    const left = app.scale(margin) - scroll.x;
    const top = app.scale(margin + caption) - scroll.y;
    sizing.place(left, top);
    _ = win32.MoveWindow(app.host, left, top, app.scale(form.width), app.scale(form.height), 1);
}

// shows the surface scrolled to where `scroll` has it
fn scrolled() void {
    place();
    invalidate();
}

// keeps what a drag on the form holds in view as the mouse goes past the
// surface's edge; `p` is a point of the form's window
fn reveal(p: win32.POINT) void {
    var at = p;
    _ = win32.MapWindowPoints(app.host, app.surface, @ptrCast(&at), 1);
    if (scroll.follow(at)) scrolled();
}

/// Has the surface and the form drawn again
pub fn invalidate() void {
    _ = win32.InvalidateRect(app.surface, null, 0);
    _ = win32.InvalidateRect(app.host, null, 0);
    marks.update();
}

/// Whether the mouse is moving or sizing controls, or drawing a band;
/// commands on the selection wait until it is done
pub fn busy() bool {
    return drag != null or band != null or sizing.busy();
}

/// Ends a drag, as one step, and drops a band, before the form is replaced
pub fn finish() void {
    endDrag();
    endBand(false);
    if (win32.GetCapture() == app.host) _ = win32.ReleaseCapture();
    if (sizing.end()) _ = win32.ReleaseCapture();
}

/// Removes the selected controls
pub fn removeSelected() error{OutOfMemory}!void {
    if (busy()) return;
    try app.session.removeSelected();
    try changed();
}

/// Moves the selected controls by `dx` and `dy` steps of the grid
pub fn nudge(dx: i32, dy: i32) error{OutOfMemory}!void {
    if (busy()) return;
    try app.session.moveSelected(dx * geometry.grid, dy * geometry.grid);
    try changed();
}

/// Lines up `edge` of the selected controls with the primary's
pub fn alignSelected(edge: arrange.Edge) error{OutOfMemory}!void {
    if (busy()) return;
    properties.apply();
    try app.session.alignSelected(edge);
    try changed();
}

/// Spaces the selected controls evenly along `axis`
pub fn spaceSelected(axis: arrange.Axis) error{OutOfMemory}!void {
    if (busy()) return;
    properties.apply();
    try app.session.spaceSelected(axis);
    try changed();
}

/// Moves the selected controls in the drawing order and the tab order
pub fn restack(how: order.Move) error{OutOfMemory}!void {
    if (busy()) return;
    properties.apply();
    try app.session.restack(how);
    try changed();
}

pub fn selectAll() error{OutOfMemory}!void {
    if (busy()) return;
    properties.apply();
    try app.session.selectAll();
    invalidate();
    properties.refresh();
}

// a drag is one step of the history, which closes when it ends
fn endDrag() void {
    if (drag == null) return;
    drag = null;
    app.session.end() catch app.alert("Out of memory.");
    properties.refresh();
    app.showTitle();
}

// a band selects what it touches when the button is let go; `apply` is
// false when the mouse was taken away instead
fn endBand(apply: bool) void {
    const b = band orelse return;
    band = null;
    if (apply) app.session.selectTouching(b.rect(), b.keep) catch app.alert("Out of memory.");
    marks.hideBand();
    invalidate();
    properties.refresh();
}

// a press of the button on the form: a control taken hold of, or a band
// begun on empty form. `toggled` is Shift or Ctrl held.
fn press(hwnd: win32.HWND, x: i32, y: i32, toggled: bool) error{OutOfMemory}!void {
    if (app.session.hit(x, y)) |hit| {
        // a handle sizes its own control alone, which becomes the primary
        const held = try app.session.click(hit.index, toggled and hit.part == .body);
        if (!held) return;
        try app.session.begin();
        drag = .{ .index = hit.index, .part = hit.part, .start = Session.rect(&app.session.controls.items[hit.index]), .x = x, .y = y };
    } else {
        if (!toggled) app.session.selectNone();
        band = .{ .x = x, .y = y, .to_x = x, .to_y = y, .keep = toggled };
    }
    _ = win32.SetCapture(hwnd);
}

// moves what is held as the mouse moves: the selected controls together
// by the body of one of them, or one control by a handle
fn follow(d: Drag, x: i32, y: i32) void {
    const session = &app.session;
    const r = geometry.drag(d.start, d.part, x - d.x, y - d.y);
    // within a step nothing is recorded, so nothing is allocated
    if (d.part == .body) {
        const now = Session.rect(&session.controls.items[d.index]);
        session.moveSelected(r.x - now.x, r.y - now.y) catch {};
        for (session.selection.items.items) |index| controls.move(index);
    } else {
        session.place(d.index, r) catch {};
        controls.move(d.index);
    }
}

/// Shows the form after a change, with its properties and title
pub fn changed() error{OutOfMemory}!void {
    try rebuild();
    properties.refresh();
    app.showTitle();
}

// the surface's background and the form's window: a border, and a title
// bar over the client area, which the host covers
fn paintSurface(hwnd: win32.HWND, dc: ?win32.HDC) void {
    var area = std.mem.zeroes(win32.RECT);
    _ = win32.GetClientRect(hwnd, &area);
    _ = win32.FillRect(dc, &area, win32.GetSysColorBrush(win32.COLOR_APPWORKSPACE));
    const form = &app.session.form;
    const border = win32.CreateSolidBrush(.rgb(0x70, 0x70, 0x70));
    defer _ = win32.DeleteObject(border);
    const left = app.scale(margin) - scroll.x;
    const top = app.scale(margin) - scroll.y;
    const right = left + app.scale(form.width);
    const bottom = top + app.scale(caption) + app.scale(form.height);
    _ = win32.FillRect(dc, &.{ .left = left - 1, .top = top - 1, .right = right + 1, .bottom = bottom + 1 }, border);
    const bar = win32.CreateSolidBrush(.rgb(0xff, 0xff, 0xff));
    defer _ = win32.DeleteObject(bar);
    var title_rect: win32.RECT = .{ .left = left, .top = top, .right = right, .bottom = top + app.scale(caption) };
    _ = win32.FillRect(dc, &title_rect, bar);
    title_rect.left += app.scale(10);
    const title = std.unicode.utf8ToUtf16LeAllocZ(app.gpa, form.title) catch return;
    defer app.gpa.free(title);
    const old = win32.SelectObject(dc, app.font);
    defer _ = win32.SelectObject(dc, old);
    _ = win32.SetBkMode(dc, win32.TRANSPARENT);
    _ = win32.DrawTextW(dc, title.ptr, @intCast(title.len), &title_rect, .{ .SINGLELINE = 1, .VCENTER = 1, .END_ELLIPSIS = 1 });
    sizing.paint(dc);
}

// the form's size after a drag of a handle, in the properties and the title
fn sized() void {
    properties.refresh();
    app.showTitle();
}

fn surfaceProc(hwnd: win32.HWND, message: u32, wparam: win32.WPARAM, lparam: win32.LPARAM) callconv(.winapi) win32.LRESULT {
    switch (message) {
        // the picture is drawn whole in WM_PAINT, never erased first
        win32.WM_ERASEBKGND => return 1,
        win32.WM_PAINT => {
            var ps: win32.PAINTSTRUCT = undefined;
            const target = win32.BeginPaint(hwnd, &ps);
            defer _ = win32.EndPaint(hwnd, &ps);
            // into a buffer, put on the window at once
            var dc: ?win32.HDC = null;
            const buffer = win32.BeginBufferedPaint(target, &ps.rcPaint, win32.BPBF_COMPATIBLEBITMAP, null, &dc);
            if (buffer == 0) {
                paintSurface(hwnd, target);
                return 0;
            }
            paintSurface(hwnd, dc);
            _ = win32.EndBufferedPaint(buffer, 1);
            return 0;
        },
        win32.WM_LBUTTONDOWN => {
            // a handle of the form's size
            if (sizing.press(hwnd, win32.pointFromLparam(lparam)) catch false) return 0;
            // beside the form: nothing is selected, and the properties are the form's
            app.session.selectNone();
            _ = win32.SetFocus(app.host);
            invalidate();
            properties.refresh();
            return 0;
        },
        win32.WM_MOUSEMOVE => {
            // as on the form, only moves made with the button held
            const keys: win32.MODIFIERKEYS_FLAGS = @bitCast(@as(u32, @truncate(wparam)));
            if (keys.LBUTTON == 0) return 0;
            const p = win32.pointFromLparam(lparam);
            if (sizing.follow(p)) {
                rebuild() catch {};
                if (scroll.follow(p)) scrolled();
            }
            return 0;
        },
        win32.WM_LBUTTONUP => {
            if (sizing.end()) {
                _ = win32.ReleaseCapture();
                sized();
            }
            return 0;
        },
        win32.WM_CAPTURECHANGED => {
            if (sizing.end()) sized();
            return 0;
        },
        win32.WM_SIZE => {
            scrolled();
            return 0;
        },
        win32.WM_HSCROLL, win32.WM_VSCROLL => {
            if (scroll.onBar(message == win32.WM_VSCROLL, wparam)) scrolled();
            return 0;
        },
        // the form's window passes the wheel up to the surface
        win32.WM_MOUSEWHEEL, win32.WM_MOUSEHWHEEL => {
            const keys: win32.MODIFIERKEYS_FLAGS = @bitCast(@as(u32, @truncate(wparam)));
            if (scroll.onWheel(message == win32.WM_MOUSEHWHEEL or keys.SHIFT == 1, wparam)) scrolled();
            return 0;
        },
        win32.WM_SETCURSOR => {
            // the form's handles show which way they size it
            if (@as(u16, @truncate(@as(usize, @bitCast(lparam)))) == win32.HTCLIENT) {
                var p: win32.POINT = undefined;
                if (win32.GetCursorPos(&p) != 0 and win32.ScreenToClient(hwnd, &p) != 0) {
                    if (sizing.at(p)) |part| {
                        _ = win32.SetCursor(win32.LoadCursorW(null, sizing.cursor(part)));
                        return 1;
                    }
                }
            }
            return win32.DefWindowProcW(hwnd, message, wparam, lparam);
        },
        else => return win32.DefWindowProcW(hwnd, message, wparam, lparam),
    }
}

fn hostProc(hwnd: win32.HWND, message: u32, wparam: win32.WPARAM, lparam: win32.LPARAM) callconv(.winapi) win32.LRESULT {
    switch (message) {
        win32.WM_ERASEBKGND => return 1,
        win32.WM_PAINT => {
            // one fill where no control covers the form
            var ps: win32.PAINTSTRUCT = undefined;
            const dc = win32.BeginPaint(hwnd, &ps);
            defer _ = win32.EndPaint(hwnd, &ps);
            _ = win32.FillRect(dc, &ps.rcPaint, win32.GetSysColorBrush(win32.COLOR_BTNFACE));
            return 0;
        },
        win32.WM_LBUTTONDOWN => {
            _ = win32.SetFocus(hwnd);
            endDrag();
            endBand(false);
            const p = win32.pointFromLparam(lparam);
            const x = app.unscale(p.x);
            const y = app.unscale(p.y);
            if (taborder.on) {
                taborder.click(x, y) catch app.alert("Out of memory.");
                return 0;
            }
            if (app.tool) |kind| {
                _ = app.session.add(kind, x, y) catch return 0;
                app.tool = null;
                _ = win32.SendMessageW(app.toolbox, win32.LB_SETCURSEL, 0, 0);
                changed() catch {};
                return 0;
            }
            // the keys held come with the message, not from the keyboard's state now
            const keys: win32.MODIFIERKEYS_FLAGS = @bitCast(@as(u32, @truncate(wparam)));
            const toggled = keys.SHIFT == 1 or keys.CONTROL == 1;
            press(hwnd, x, y, toggled) catch app.alert("Out of memory.");
            invalidate();
            properties.refresh();
            return 0;
        },
        win32.WM_MOUSEMOVE => {
            const p = win32.pointFromLparam(lparam);
            const x = app.unscale(p.x);
            const y = app.unscale(p.y);
            // a drag or a band follows only moves made with the button held;
            // Windows also sends one when windows change under the mouse
            const keys: win32.MODIFIERKEYS_FLAGS = @bitCast(@as(u32, @truncate(wparam)));
            if (busy() and keys.LBUTTON == 0) return 0;
            if (drag) |d| {
                follow(d, x, y);
                marks.update();
                _ = win32.SetCursor(win32.LoadCursorW(null, cursor(d.part)));
                reveal(p);
            } else if (band) |*b| {
                b.to_x = x;
                b.to_y = y;
                marks.showBand(b.rect());
                reveal(p);
            } else if (taborder.on) {
                _ = win32.SetCursor(win32.LoadCursorW(null, win32.IDC_ARROW));
            } else if (app.tool != null) {
                _ = win32.SetCursor(win32.LoadCursorW(null, win32.IDC_CROSS));
            } else {
                const part: ?geometry.Part = if (app.session.hit(x, y)) |hit| hit.part else null;
                _ = win32.SetCursor(win32.LoadCursorW(null, if (part) |held| cursor(held) else win32.IDC_ARROW));
            }
            return 0;
        },
        win32.WM_LBUTTONUP => {
            if (drag == null and band == null) return 0;
            endDrag();
            endBand(true);
            _ = win32.ReleaseCapture();
            return 0;
        },
        win32.WM_CAPTURECHANGED => {
            endDrag();
            endBand(false);
            return 0;
        },
        else => return win32.DefWindowProcW(hwnd, message, wparam, lparam),
    }
}

fn cursor(part: geometry.Part) [*:0]align(1) const u16 {
    return switch (part) {
        .body => win32.IDC_SIZEALL,
        .n, .s => win32.IDC_SIZENS,
        .e, .w => win32.IDC_SIZEWE,
        .ne, .sw => win32.IDC_SIZENESW,
        .nw, .se => win32.IDC_SIZENWSE,
    };
}
