//! The design surface: the form drawn as a window, with its controls as
//! real Win32 controls that the mouse selects, moves and sizes

const std = @import("std");

const App = @import("App.zig");
const Form = @import("../form/Form.zig");
const Session = @import("../designer/Session.zig");
const arrange = @import("../designer/arrange.zig");
const geometry = @import("../designer/geometry.zig");
const kinds = @import("../form/kinds.zig");
const marks = @import("marks.zig");
const properties = @import("properties.zig");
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
/// The controls' windows, one per control in its order; null for a window that
/// could not be made
var children: std.ArrayList(?win32.HWND) = .empty;

pub fn register(instance: ?win32.HINSTANCE) void {
    _ = win32.RegisterClassExW(&std.mem.zeroInit(win32.WNDCLASSEXW, .{
        .cbSize = @sizeOf(win32.WNDCLASSEXW),
        .lpfnWndProc = surfaceProc,
        .hInstance = instance,
        .hCursor = win32.LoadCursorW(null, win32.IDC_ARROW),
        .hbrBackground = win32.GetSysColorBrush(win32.COLOR_APPWORKSPACE),
        .lpszClassName = surface_class,
    }));
    _ = win32.RegisterClassExW(&std.mem.zeroInit(win32.WNDCLASSEXW, .{
        .cbSize = @sizeOf(win32.WNDCLASSEXW),
        .lpfnWndProc = hostProc,
        .hInstance = instance,
        // none: the host sets the cursor as the mouse moves
        .hCursor = null,
        .hbrBackground = win32.GetSysColorBrush(win32.COLOR_BTNFACE),
        .lpszClassName = host_class,
    }));
    marks.register(instance);
}

/// Makes the surface and the form on it, as children of the frame
pub fn create(parent: ?win32.HWND) void {
    app.surface = win32.CreateWindowExW(win32.WS_EX_CLIENTEDGE, surface_class, null, .{ .CHILD = 1, .VISIBLE = 1, .CLIPCHILDREN = 1 }, 0, 0, 0, 0, parent, null, app.instance, null);
    app.host = win32.CreateWindowExW(.{}, host_class, null, .{ .CHILD = 1, .VISIBLE = 1, .CLIPCHILDREN = 1 }, 0, 0, 0, 0, app.surface, null, app.instance, null);
    marks.create();
}

/// Shows the form as the session has it now: its size, title and controls
pub fn rebuild() error{OutOfMemory}!void {
    for (children.items) |child| {
        if (child) |c| _ = win32.DestroyWindow(c);
    }
    children.clearRetainingCapacity();
    try children.ensureTotalCapacity(app.gpa, app.session.controls.items.len);
    const form = &app.session.form;
    _ = win32.MoveWindow(app.host, app.scale(margin), app.scale(margin + caption), app.scale(form.width), app.scale(form.height), 1);
    for (app.session.controls.items) |*control| {
        const info = control.kind.info();
        const style = @as(u32, @bitCast(win32.WINDOW_STYLE{ .CHILD = 1, .VISIBLE = 1, .CLIPSIBLINGS = 1 })) | info.style;
        const class = try app.wide(info.class);
        defer app.gpa.free(class);
        const text = try app.wide(control.text);
        defer app.gpa.free(text);
        const child = win32.CreateWindowExW(@bitCast(info.ex_style), class, text, @bitCast(style), app.scale(control.x), app.scale(control.y), app.scale(control.width), app.scale(control.height), app.host, null, app.instance, null);
        children.appendAssumeCapacity(child);
        const made = child orelse continue;
        _ = win32.SendMessageW(made, win32.WM_SETFONT, @intFromPtr(app.font), 1);
        _ = win32.SetWindowSubclass(made, passThrough, 1, 0);
    }
    invalidate();
}

/// Has the surface and the form drawn again
pub fn invalidate() void {
    _ = win32.InvalidateRect(app.surface, null, 1);
    _ = win32.InvalidateRect(app.host, null, 1);
}

/// Whether the mouse is moving or sizing controls, or drawing a band;
/// commands on the selection wait until it is done
pub fn busy() bool {
    return drag != null or band != null;
}

/// Ends a drag, as one step, and drops a band, before the form is replaced
pub fn finish() void {
    endDrag();
    endBand(false);
    if (win32.GetCapture() == app.host) _ = win32.ReleaseCapture();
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
        for (session.selection.items.items) |index| moveChild(index);
    } else {
        session.place(d.index, r) catch {};
        moveChild(d.index);
    }
}

fn moveChild(index: usize) void {
    if (index >= children.items.len) return;
    const child = children.items[index] orelse return;
    const control = &app.session.controls.items[index];
    _ = win32.MoveWindow(child, app.scale(control.x), app.scale(control.y), app.scale(control.width), app.scale(control.height), 1);
}

fn changed() error{OutOfMemory}!void {
    try rebuild();
    properties.refresh();
    app.showTitle();
}

// a control on the form lets the mouse through to the form, which edits it
fn passThrough(hwnd: ?win32.HWND, message: u32, wparam: win32.WPARAM, lparam: win32.LPARAM, id: usize, data: usize) callconv(.winapi) win32.LRESULT {
    _ = id;
    _ = data;
    if (message == win32.WM_NCHITTEST) return win32.HTTRANSPARENT;
    return win32.DefSubclassProc(hwnd, message, wparam, lparam);
}

fn surfaceProc(hwnd: win32.HWND, message: u32, wparam: win32.WPARAM, lparam: win32.LPARAM) callconv(.winapi) win32.LRESULT {
    switch (message) {
        win32.WM_PAINT => {
            var ps: win32.PAINTSTRUCT = undefined;
            const dc = win32.BeginPaint(hwnd, &ps);
            defer _ = win32.EndPaint(hwnd, &ps);
            const form = &app.session.form;
            // the form's window: a border, and a title bar over the client area
            const border = win32.CreateSolidBrush(.rgb(0x70, 0x70, 0x70));
            defer _ = win32.DeleteObject(border);
            const left = app.scale(margin);
            const top = app.scale(margin);
            const right = left + app.scale(form.width);
            const bottom = top + app.scale(caption) + app.scale(form.height);
            _ = win32.FillRect(dc, &.{ .left = left - 1, .top = top - 1, .right = right + 1, .bottom = bottom + 1 }, border);
            const bar = win32.CreateSolidBrush(.rgb(0xff, 0xff, 0xff));
            defer _ = win32.DeleteObject(bar);
            var title_rect: win32.RECT = .{ .left = left, .top = top, .right = right, .bottom = top + app.scale(caption) };
            _ = win32.FillRect(dc, &title_rect, bar);
            title_rect.left += app.scale(10);
            const title = std.unicode.utf8ToUtf16LeAllocZ(app.gpa, form.title) catch return 0;
            defer app.gpa.free(title);
            const old = win32.SelectObject(dc, app.font);
            defer _ = win32.SelectObject(dc, old);
            _ = win32.SetBkMode(dc, win32.TRANSPARENT);
            _ = win32.DrawTextW(dc, title.ptr, @intCast(title.len), &title_rect, .{ .SINGLELINE = 1, .VCENTER = 1, .END_ELLIPSIS = 1 });
            return 0;
        },
        win32.WM_LBUTTONDOWN => {
            // beside the form: nothing is selected, and the properties are the form's
            app.session.selectNone();
            _ = win32.SetFocus(app.host);
            invalidate();
            properties.refresh();
            return 0;
        },
        else => return win32.DefWindowProcW(hwnd, message, wparam, lparam),
    }
}

fn hostProc(hwnd: win32.HWND, message: u32, wparam: win32.WPARAM, lparam: win32.LPARAM) callconv(.winapi) win32.LRESULT {
    switch (message) {
        win32.WM_PAINT => {
            var ps: win32.PAINTSTRUCT = undefined;
            const dc = win32.BeginPaint(hwnd, &ps);
            defer _ = win32.EndPaint(hwnd, &ps);
            marks.paint(dc);
            return 0;
        },
        win32.WM_LBUTTONDOWN => {
            _ = win32.SetFocus(hwnd);
            endDrag();
            endBand(false);
            const p = win32.pointFromLparam(lparam);
            const x = app.unscale(p.x);
            const y = app.unscale(p.y);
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
                _ = win32.InvalidateRect(hwnd, null, 1);
                _ = win32.SetCursor(win32.LoadCursorW(null, cursor(d.part)));
            } else if (band) |*b| {
                b.to_x = x;
                b.to_y = y;
                marks.showBand(b.rect());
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
