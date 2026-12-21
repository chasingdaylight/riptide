//! The design surface: the form drawn as a window, with its controls as
//! real Win32 controls that the mouse selects, moves and sizes

const std = @import("std");

const App = @import("App.zig");
const Form = @import("../form/Form.zig");
const Session = @import("../designer/Session.zig");
const geometry = @import("../designer/geometry.zig");
const kinds = @import("../form/kinds.zig");
const properties = @import("properties.zig");
const win32 = @import("../win32/api.zig");

const L = win32.L;
const app = &App.app;

const surface_class = L("RiptideSurface");
const host_class = L("RiptideFormHost");

// where the form's window is drawn on the surface, and its title bar's height
const margin = 24;
const caption = 30;

/// A control being dragged: where it and the mouse were at the start
const Drag = struct { index: usize, part: geometry.Part, start: geometry.Rect, x: i32, y: i32 };

var drag: ?Drag = null;
var children: std.ArrayList(win32.HWND) = .empty;

pub fn register(instance: ?win32.HINSTANCE) void {
    _ = win32.RegisterClassExW(&.{
        .lpfnWndProc = surfaceProc,
        .hInstance = instance,
        .hCursor = win32.LoadCursorW(null, win32.IDC_ARROW),
        .hbrBackground = win32.GetSysColorBrush(win32.COLOR_APPWORKSPACE),
        .lpszClassName = surface_class,
    });
    _ = win32.RegisterClassExW(&.{
        .lpfnWndProc = hostProc,
        .hInstance = instance,
        // none: the host sets the cursor as the mouse moves
        .hCursor = null,
        .hbrBackground = win32.GetSysColorBrush(win32.COLOR_BTNFACE),
        .lpszClassName = host_class,
    });
}

/// Makes the surface and the form on it, as children of the frame
pub fn create(parent: ?win32.HWND) void {
    app.surface = win32.CreateWindowExW(win32.WS_EX_CLIENTEDGE, surface_class, null, win32.WS_CHILD | win32.WS_VISIBLE | win32.WS_CLIPCHILDREN, 0, 0, 0, 0, parent, null, app.instance, null);
    app.host = win32.CreateWindowExW(0, host_class, null, win32.WS_CHILD | win32.WS_VISIBLE | win32.WS_CLIPCHILDREN, 0, 0, 0, 0, app.surface, null, app.instance, null);
}

/// Shows the form as the session has it now: its size, title and controls
pub fn rebuild() error{OutOfMemory}!void {
    for (children.items) |child| _ = win32.DestroyWindow(child);
    children.clearRetainingCapacity();
    const form = &app.session.form;
    _ = win32.MoveWindow(app.host, app.scale(margin), app.scale(margin + caption), app.scale(form.width), app.scale(form.height), 1);
    for (app.session.controls.items) |*control| {
        const info = control.kind.info();
        var style = win32.WS_CHILD | win32.WS_VISIBLE | win32.WS_CLIPSIBLINGS;
        for (info.styles) |s| style |= s.value;
        var ex_style: u32 = 0;
        for (info.ex_styles) |s| ex_style |= s.value;
        const class = try app.wide(info.class);
        defer app.gpa.free(class);
        const text = try app.wide(control.text);
        defer app.gpa.free(text);
        const child = win32.CreateWindowExW(ex_style, class, text, style, app.scale(control.x), app.scale(control.y), app.scale(control.width), app.scale(control.height), app.host, null, app.instance, null) orelse continue;
        _ = win32.SendMessageW(child, win32.WM_SETFONT, @intFromPtr(app.font), 1);
        _ = win32.SetWindowSubclass(child, passThrough, 1, 0);
        try children.append(app.gpa, child);
    }
    invalidate();
}

/// Has the surface and the form drawn again
pub fn invalidate() void {
    _ = win32.InvalidateRect(app.surface, null, 1);
    _ = win32.InvalidateRect(app.host, null, 1);
}

/// Removes the selected control, unless it is being dragged
pub fn removeSelected() error{OutOfMemory}!void {
    if (drag != null) return;
    try app.session.removeSelected();
    try changed();
}

/// Moves the selected control by `dx` and `dy` steps of the grid, unless it is being dragged
pub fn nudge(dx: i32, dy: i32) error{OutOfMemory}!void {
    if (drag != null) return;
    const index = app.session.selected orelse return;
    var r = Session.rect(&app.session.controls.items[index]);
    r.x += dx * geometry.grid;
    r.y += dy * geometry.grid;
    try app.session.place(index, r);
    try changed();
}

// a drag is one step of the history, which closes when it ends
fn endDrag() void {
    if (drag == null) return;
    drag = null;
    app.session.end() catch app.alert("Out of memory.");
    properties.refresh();
    app.showTitle();
}

fn changed() error{OutOfMemory}!void {
    try rebuild();
    properties.refresh();
    app.showTitle();
}

// a control on the form lets the mouse through to the form, which edits it
fn passThrough(hwnd: win32.HWND, message: c_uint, wparam: win32.WPARAM, lparam: win32.LPARAM, id: usize, data: usize) callconv(.winapi) win32.LRESULT {
    _ = id;
    _ = data;
    if (message == win32.WM_NCHITTEST) return win32.HTTRANSPARENT;
    return win32.DefSubclassProc(hwnd, message, wparam, lparam);
}

fn surfaceProc(hwnd: win32.HWND, message: c_uint, wparam: win32.WPARAM, lparam: win32.LPARAM) callconv(.winapi) win32.LRESULT {
    switch (message) {
        win32.WM_PAINT => {
            var ps: win32.PAINTSTRUCT = undefined;
            const dc = win32.BeginPaint(hwnd, &ps);
            defer _ = win32.EndPaint(hwnd, &ps);
            const form = &app.session.form;
            // the form's window: a border, and a title bar over the client area
            const border = win32.CreateSolidBrush(win32.rgb(0x70, 0x70, 0x70));
            defer _ = win32.DeleteObject(border);
            const left = app.scale(margin);
            const top = app.scale(margin);
            const right = left + app.scale(form.width);
            const bottom = top + app.scale(caption) + app.scale(form.height);
            _ = win32.FillRect(dc, &.{ .left = left - 1, .top = top - 1, .right = right + 1, .bottom = bottom + 1 }, border);
            const bar = win32.CreateSolidBrush(win32.rgb(0xff, 0xff, 0xff));
            defer _ = win32.DeleteObject(bar);
            var title_rect: win32.RECT = .{ .left = left, .top = top, .right = right, .bottom = top + app.scale(caption) };
            _ = win32.FillRect(dc, &title_rect, bar);
            title_rect.left += app.scale(10);
            const title = std.unicode.utf8ToUtf16LeAllocZ(app.gpa, form.title) catch return 0;
            defer app.gpa.free(title);
            const old = win32.SelectObject(dc, app.font);
            defer _ = win32.SelectObject(dc, old);
            _ = win32.SetBkMode(dc, win32.TRANSPARENT);
            _ = win32.DrawTextW(dc, title.ptr, @intCast(title.len), &title_rect, win32.DT_SINGLELINE | win32.DT_VCENTER | win32.DT_END_ELLIPSIS);
            return 0;
        },
        win32.WM_LBUTTONDOWN => {
            // beside the form: nothing is selected, and the properties are the form's
            app.session.selected = null;
            _ = win32.SetFocus(app.host);
            invalidate();
            properties.refresh();
            return 0;
        },
        else => return win32.DefWindowProcW(hwnd, message, wparam, lparam),
    }
}

fn hostProc(hwnd: win32.HWND, message: c_uint, wparam: win32.WPARAM, lparam: win32.LPARAM) callconv(.winapi) win32.LRESULT {
    switch (message) {
        win32.WM_PAINT => {
            var ps: win32.PAINTSTRUCT = undefined;
            const dc = win32.BeginPaint(hwnd, &ps);
            defer _ = win32.EndPaint(hwnd, &ps);
            const index = app.session.selected orelse return 0;
            const r = Session.rect(&app.session.controls.items[index]);
            const blue = win32.rgb(0x00, 0x78, 0xd4);
            const pen = win32.CreatePen(win32.PS_SOLID, 1, blue);
            defer _ = win32.DeleteObject(pen);
            const old_pen = win32.SelectObject(dc, pen);
            defer _ = win32.SelectObject(dc, old_pen);
            const old_brush = win32.SelectObject(dc, win32.GetStockObject(win32.NULL_BRUSH));
            _ = win32.Rectangle(dc, app.scale(r.x) - 2, app.scale(r.y) - 2, app.scale(r.x + r.width) + 2, app.scale(r.y + r.height) + 2);
            const fill = win32.CreateSolidBrush(win32.rgb(0xff, 0xff, 0xff));
            defer _ = win32.DeleteObject(fill);
            _ = win32.SelectObject(dc, fill);
            defer _ = win32.SelectObject(dc, old_brush);
            for (geometry.handles) |part| {
                const h = geometry.handleRect(r, part);
                // drawn clear of the control, which would cover the half on it
                const cx = app.scale(h.x + @divTrunc(h.width, 2)) + offset(part, .x);
                const cy = app.scale(h.y + @divTrunc(h.height, 2)) + offset(part, .y);
                const half = app.scale(3);
                _ = win32.Rectangle(dc, cx - half, cy - half, cx + half + 1, cy + half + 1);
            }
            return 0;
        },
        win32.WM_LBUTTONDOWN => {
            _ = win32.SetFocus(hwnd);
            endDrag();
            const p = win32.point(lparam);
            const x = app.unscale(p.x);
            const y = app.unscale(p.y);
            if (app.tool) |kind| {
                _ = app.session.add(kind, x, y) catch return 0;
                app.tool = null;
                _ = win32.SendMessageW(app.toolbox, win32.LB_SETCURSEL, 0, 0);
                changed() catch {};
                return 0;
            }
            if (app.session.hit(x, y)) |hit| {
                app.session.selected = hit.index;
                app.session.begin();
                drag = .{ .index = hit.index, .part = hit.part, .start = Session.rect(&app.session.controls.items[hit.index]), .x = x, .y = y };
                _ = win32.SetCapture(hwnd);
            } else app.session.selected = null;
            invalidate();
            properties.refresh();
            return 0;
        },
        win32.WM_MOUSEMOVE => {
            const p = win32.point(lparam);
            const x = app.unscale(p.x);
            const y = app.unscale(p.y);
            if (drag) |d| {
                const r = geometry.drag(d.start, d.part, x - d.x, y - d.y);
                // within a step nothing is recorded, so nothing is allocated
                app.session.place(d.index, r) catch {};
                const control = &app.session.controls.items[d.index];
                _ = win32.MoveWindow(children.items[d.index], app.scale(control.x), app.scale(control.y), app.scale(control.width), app.scale(control.height), 1);
                _ = win32.InvalidateRect(hwnd, null, 1);
                _ = win32.SetCursor(win32.LoadCursorW(null, cursor(d.part)));
            } else if (app.tool != null) {
                _ = win32.SetCursor(win32.LoadCursorW(null, win32.IDC_CROSS));
            } else {
                const part: ?geometry.Part = if (app.session.hit(x, y)) |hit| hit.part else null;
                _ = win32.SetCursor(win32.LoadCursorW(null, if (part) |held| cursor(held) else win32.IDC_ARROW));
            }
            return 0;
        },
        win32.WM_LBUTTONUP => {
            if (drag != null) {
                endDrag();
                _ = win32.ReleaseCapture();
            }
            return 0;
        },
        win32.WM_CAPTURECHANGED => {
            endDrag();
            return 0;
        },
        else => return win32.DefWindowProcW(hwnd, message, wparam, lparam),
    }
}

// how far, in pixels, a handle is drawn from its place toward the outside
fn offset(part: geometry.Part, axis: enum { x, y }) c_int {
    const out = 3;
    return switch (axis) {
        .x => switch (part) {
            .nw, .w, .sw => -out,
            .ne, .e, .se => out,
            .n, .s, .body => 0,
        },
        .y => switch (part) {
            .nw, .n, .ne => -out,
            .sw, .s, .se => out,
            .w, .e, .body => 0,
        },
    };
}

fn cursor(part: geometry.Part) win32.Resource {
    return switch (part) {
        .body => win32.IDC_SIZEALL,
        .n, .s => win32.IDC_SIZENS,
        .e, .w => win32.IDC_SIZEWE,
        .ne, .sw => win32.IDC_SIZENESW,
        .nw, .se => win32.IDC_SIZENWSE,
    };
}
