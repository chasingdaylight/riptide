//! The handles on the design surface that size the form: drawn just outside
//! its right and bottom edges, a drag of one is one step of the history

const App = @import("App.zig");
const form_handles = @import("../designer/form_handles.zig");
const geometry = @import("../designer/geometry.zig");
const win32 = @import("rstd").win32.everything;

const app = &App.app;

/// A handle being dragged: which, the form's size and where the mouse was at the start
const Drag = struct { part: geometry.Part, start: form_handles.Size, x: i32, y: i32 };

var drag: ?Drag = null;

/// Where the form's client area begins on the surface, in the surface's pixels
var origin_x: c_int = 0;
var origin_y: c_int = 0;

/// Notes where the form's client area is on the surface
pub fn place(x: c_int, y: c_int) void {
    origin_x = x;
    origin_y = y;
}

pub fn busy() bool {
    return drag != null;
}

// a point of the surface in form pixels from the client area's corner
fn formPoint(p: win32.POINT) struct { i32, i32 } {
    return .{ app.unscale(p.x - origin_x), app.unscale(p.y - origin_y) };
}

/// The handle under a point of the surface, if any
pub fn at(p: win32.POINT) ?geometry.Part {
    const x, const y = formPoint(p);
    return form_handles.at(app.session.form.width, app.session.form.height, x, y);
}

/// Takes hold of the handle under a press of the button on the surface.
/// Returns whether there was one.
pub fn press(surface: win32.HWND, p: win32.POINT) error{OutOfMemory}!bool {
    const part = at(p) orelse return false;
    const x, const y = formPoint(p);
    const form = &app.session.form;
    try app.session.begin();
    drag = .{ .part = part, .start = .{ .width = form.width, .height = form.height }, .x = x, .y = y };
    _ = win32.SetCapture(surface);
    return true;
}

/// Sizes the form as the mouse moves with a handle held. Returns whether one is.
pub fn follow(p: win32.POINT) bool {
    const d = drag orelse return false;
    const x, const y = formPoint(p);
    const size = form_handles.drag(d.start, d.part, x - d.x, y - d.y);
    // within a step nothing is recorded, so nothing is allocated
    app.session.resizeForm(size.width, size.height) catch {};
    _ = win32.SetCursor(win32.LoadCursorW(null, cursor(d.part)));
    return true;
}

/// Lets go of the handle, closing the drag's step. Returns whether one was held.
pub fn end() bool {
    if (drag == null) return false;
    drag = null;
    app.session.end() catch app.alert("Out of memory.");
    return true;
}

pub fn cursor(part: geometry.Part) [*:0]align(1) const u16 {
    return switch (part) {
        .e => win32.IDC_SIZEWE,
        .s => win32.IDC_SIZENS,
        else => win32.IDC_SIZENWSE,
    };
}

/// Draws the handles, white with a dark edge as the form's border
pub fn paint(dc: ?win32.HDC) void {
    const pen = win32.CreatePen(win32.PS_SOLID, 1, .rgb(0x70, 0x70, 0x70));
    defer _ = win32.DeleteObject(pen);
    const old_pen = win32.SelectObject(dc, pen);
    defer _ = win32.SelectObject(dc, old_pen);
    const old_brush = win32.SelectObject(dc, win32.GetStockObject(win32.WHITE_BRUSH));
    defer _ = win32.SelectObject(dc, old_brush);
    const form = &app.session.form;
    for (form_handles.parts) |part| {
        const r = form_handles.rect(form.width, form.height, part);
        const left = origin_x + app.scale(r.x);
        const top = origin_y + app.scale(r.y);
        _ = win32.Rectangle(dc, left, top, origin_x + app.scale(r.x + r.width), origin_y + app.scale(r.y + r.height));
    }
}
