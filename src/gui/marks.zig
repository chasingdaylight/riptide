//! What the design surface draws over the form: the marks of the selected
//! controls and the rubber band

const std = @import("std");

const App = @import("App.zig");
const Session = @import("../designer/Session.zig");
const geometry = @import("../designer/geometry.zig");
const win32 = @import("rstd").win32.everything;

const app = &App.app;

// the band is four thin windows above the controls, which a drawing on
// the form would pass under
const edge_class = win32.L("RiptideBandEdge");
var edges: [4]?win32.HWND = @splat(null);

/// Draws a frame and handles around each selected control on the form's
/// client area; the primary's handles are filled, the others' hollow
pub fn paint(dc: ?win32.HDC) void {
    const session = &app.session;
    const lead = session.primary() orelse return;
    const blue: win32.COLORREF = .rgb(0x00, 0x78, 0xd4);
    const pen = win32.CreatePen(win32.PS_SOLID, 1, blue);
    defer _ = win32.DeleteObject(pen);
    const solid = win32.CreateSolidBrush(blue);
    defer _ = win32.DeleteObject(solid);
    const hollow = win32.CreateSolidBrush(.rgb(0xff, 0xff, 0xff));
    defer _ = win32.DeleteObject(hollow);
    const old_pen = win32.SelectObject(dc, pen);
    defer _ = win32.SelectObject(dc, old_pen);
    const old_brush = win32.SelectObject(dc, win32.GetStockObject(win32.NULL_BRUSH));
    defer _ = win32.SelectObject(dc, old_brush);
    for (session.selection.items.items) |index| {
        const r = Session.rect(&session.controls.items[index]);
        _ = win32.SelectObject(dc, win32.GetStockObject(win32.NULL_BRUSH));
        _ = win32.Rectangle(dc, app.scale(r.x) - 2, app.scale(r.y) - 2, app.scale(r.x + r.width) + 2, app.scale(r.y + r.height) + 2);
        _ = win32.SelectObject(dc, if (index == lead) solid else hollow);
        for (geometry.handles) |part| {
            const h = geometry.handleRect(r, part);
            // drawn clear of the control, which would cover the half on it
            const cx = app.scale(h.x + @divTrunc(h.width, 2)) + offset(part, .x);
            const cy = app.scale(h.y + @divTrunc(h.height, 2)) + offset(part, .y);
            const half = app.scale(3);
            _ = win32.Rectangle(dc, cx - half, cy - half, cx + half + 1, cy + half + 1);
        }
    }
}

pub fn register(instance: ?win32.HINSTANCE) void {
    _ = win32.RegisterClassExW(&std.mem.zeroInit(win32.WNDCLASSEXW, .{
        .cbSize = @sizeOf(win32.WNDCLASSEXW),
        .lpfnWndProc = edgeProc,
        .hInstance = instance,
        .hbrBackground = win32.GetStockObject(win32.DKGRAY_BRUSH),
        .lpszClassName = edge_class,
    }));
}

/// Makes the band's edges, hidden, on the form's client area
pub fn create() void {
    for (&edges) |*edge| edge.* = win32.CreateWindowExW(.{}, edge_class, null, .{ .CHILD = 1, .CLIPSIBLINGS = 1 }, 0, 0, 0, 0, app.host, null, app.instance, null);
}

/// Shows the rubber band at `r`, in the form's pixels, over the form and its controls
pub fn showBand(r: geometry.Rect) void {
    const left = app.scale(r.x);
    const top = app.scale(r.y);
    const width = app.scale(r.x + r.width) - left + 1;
    const height = app.scale(r.y + r.height) - top + 1;
    showEdge(0, left, top, width, 1);
    showEdge(1, left, top + height - 1, width, 1);
    showEdge(2, left, top, 1, height);
    showEdge(3, left + width - 1, top, 1, height);
}

pub fn hideBand() void {
    for (edges) |edge| _ = win32.ShowWindow(edge, win32.SW_HIDE);
}

fn showEdge(i: usize, x: c_int, y: c_int, width: c_int, height: c_int) void {
    _ = win32.SetWindowPos(edges[i], null, x, y, width, height, .{ .SHOWWINDOW = 1, .NOACTIVATE = 1 });
}

// the band lets the mouse through to the form
fn edgeProc(hwnd: win32.HWND, message: u32, wparam: win32.WPARAM, lparam: win32.LPARAM) callconv(.winapi) win32.LRESULT {
    if (message == win32.WM_NCHITTEST) return win32.HTTRANSPARENT;
    return win32.DefWindowProcW(hwnd, message, wparam, lparam);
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
