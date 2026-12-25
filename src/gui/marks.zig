//! What the design surface draws over the form: the marks of the selected
//! controls, or their numbers in tab-order mode, and the rubber band. Both
//! are windows above the controls, which a drawing on the form would pass
//! under.

const std = @import("std");

const Host = @import("Host.zig");
const Session = @import("../designer/Session.zig");
const geometry = @import("../designer/geometry.zig");
const line = @import("table.zig");
const order = @import("../designer/order.zig");
const selection_marks = @import("../designer/marks.zig");
const tab_order_mode = @import("../designer/tab_order_mode.zig");
const win32 = @import("rstd").win32.everything;

const edge_class = win32.L("RiptideBandEdge");
const overlay_class = win32.L("RiptideMarks");

/// The windows of a surface's marks
pub const Windows = struct {
    /// The band's four thin edges
    edges: [4]?win32.HWND = @splat(null),
    /// The marks: a window over the whole form, shaped to them
    overlay: ?win32.HWND = null,
};

/// Shows the marks of the selected controls as they are now: a frame and
/// handles around each; the primary's handles are filled, the others' hollow.
/// In tab-order mode, the controls' numbers instead.
pub fn update(h: *Host) void {
    const d = h.design;
    const session = &d.session;
    const overlay = h.marks.overlay;
    if (session.selection.count() == 0 and !(d.tab_order and session.controls.items.len > 0)) {
        _ = win32.ShowWindow(overlay, win32.SW_HIDE);
        return;
    }
    const shape = win32.CreateRectRgn(0, 0, 0, 0) orelse return;
    if (d.tab_order) {
        const places = tab_order_mode.places(h.gpa, d) catch {
            _ = win32.DeleteObject(shape);
            return;
        };
        defer h.gpa.free(places);
        for (session.controls.items, places) |*control, n| addBox(shape, scaled(h, order.numberBox(control, n)));
    }
    for (session.selection.items.items) |index| {
        const m = selection_marks.of(Session.rect(&session.controls.items[index]), h.dpi);
        for (selection_marks.edges(m.frame)) |edge| addBox(shape, edge);
        for (m.handles) |box| addBox(shape, box);
    }
    var area = std.mem.zeroes(win32.RECT);
    _ = win32.GetClientRect(h.client, &area);
    // above every control, and shaped to the marks, so that the controls show between them (null is HWND_TOP)
    _ = win32.SetWindowPos(overlay, null, 0, 0, area.right, area.bottom, .{ .SHOWWINDOW = 1, .NOACTIVATE = 1 });
    // the window takes the region
    _ = win32.SetWindowRgn(overlay, shape, 1);
    _ = win32.InvalidateRect(overlay, null, 0);
}

// a box of the form in the window's pixels
fn scaled(h: *const Host, r: geometry.Rect) geometry.Rect {
    const x = h.scale(r.x);
    const y = h.scale(r.y);
    return .{ .x = x, .y = y, .width = h.scale(r.x + r.width) - x, .height = h.scale(r.y + r.height) - y };
}

fn addBox(shape: win32.HRGN, r: geometry.Rect) void {
    const piece = win32.CreateRectRgn(r.x, r.y, r.x + r.width, r.y + r.height) orelse return;
    defer _ = win32.DeleteObject(piece);
    _ = win32.CombineRgn(shape, shape, piece, win32.RGN_OR);
}

fn paint(h: *Host, dc: ?win32.HDC) void {
    if (h.design.tab_order) return paintNumbers(h, dc);
    const session = &h.design.session;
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
        const m = selection_marks.of(Session.rect(&session.controls.items[index]), h.dpi);
        _ = win32.SelectObject(dc, win32.GetStockObject(win32.NULL_BRUSH));
        _ = win32.Rectangle(dc, m.frame.x, m.frame.y, m.frame.x + m.frame.width, m.frame.y + m.frame.height);
        _ = win32.SelectObject(dc, if (index == lead) solid else hollow);
        for (m.handles) |handle| _ = win32.Rectangle(dc, handle.x, handle.y, handle.x + handle.width, handle.y + handle.height);
    }
}

// each control's number in the tab order, those given a new place in this
// round filled
fn paintNumbers(h: *Host, dc: ?win32.HDC) void {
    const blue: win32.COLORREF = .rgb(0x00, 0x78, 0xd4);
    const white: win32.COLORREF = .rgb(0xff, 0xff, 0xff);
    const pen = win32.CreatePen(win32.PS_SOLID, 1, blue);
    defer _ = win32.DeleteObject(pen);
    const solid = win32.CreateSolidBrush(blue);
    defer _ = win32.DeleteObject(solid);
    const hollow = win32.CreateSolidBrush(white);
    defer _ = win32.DeleteObject(hollow);
    const old_pen = win32.SelectObject(dc, pen);
    defer _ = win32.SelectObject(dc, old_pen);
    const old_brush = win32.SelectObject(dc, hollow);
    defer _ = win32.SelectObject(dc, old_brush);
    const old_font = win32.SelectObject(dc, h.font);
    defer _ = win32.SelectObject(dc, old_font);
    _ = win32.SetBkMode(dc, win32.TRANSPARENT);
    const places = tab_order_mode.places(h.gpa, h.design) catch return;
    defer h.gpa.free(places);
    var digits: [20]u16 = undefined;
    for (h.design.session.controls.items, places) |*control, place| {
        const r = scaled(h, order.numberBox(control, place));
        const done = place <= h.design.tab_next;
        _ = win32.SelectObject(dc, if (done) solid else hollow);
        _ = win32.SetTextColor(dc, if (done) white else blue);
        _ = win32.Rectangle(dc, r.x, r.y, r.x + r.width, r.y + r.height);
        var text: [20]u8 = undefined;
        const number = std.mem.print(&text, "{d}", .{place}) catch continue;
        for (number, digits[0..number.len]) |ch, *wide| wide.* = ch;
        var box: win32.RECT = .{ .left = r.x, .top = r.y, .right = r.x + r.width, .bottom = r.y + r.height };
        _ = win32.DrawTextW(dc, @ptrCast(&digits), @intCast(number.len), &box, .{ .SINGLELINE = 1, .VCENTER = 1, .CENTER = 1 });
    }
}

pub fn register(instance: ?win32.HINSTANCE, procedures: *const line.Procedures) void {
    _ = win32.RegisterClassExW(&std.mem.zeroInit(win32.WNDCLASSEXW, .{
        .cbSize = @sizeOf(win32.WNDCLASSEXW),
        .lpfnWndProc = procedures.windows.get(.edge),
        .hInstance = instance,
        .hbrBackground = win32.GetStockObject(win32.DKGRAY_BRUSH),
        .lpszClassName = edge_class,
    }));
    _ = win32.RegisterClassExW(&std.mem.zeroInit(win32.WNDCLASSEXW, .{
        .cbSize = @sizeOf(win32.WNDCLASSEXW),
        .lpfnWndProc = procedures.windows.get(.marks),
        .hInstance = instance,
        .lpszClassName = overlay_class,
    }));
}

/// Makes the band's edges and the marks' window, hidden, on the form's client area
pub fn create(h: *Host) void {
    for (&h.marks.edges) |*edge| edge.* = win32.CreateWindowExW(.{}, edge_class, null, .{ .CHILD = 1, .CLIPSIBLINGS = 1 }, 0, 0, 0, 0, h.client, null, h.instance, null);
    h.marks.overlay = win32.CreateWindowExW(.{}, overlay_class, null, .{ .CHILD = 1, .CLIPSIBLINGS = 1 }, 0, 0, 0, 0, h.client, null, h.instance, h);
}

/// Shows the rubber band at `r`, in the form's pixels, over the form and its controls
pub fn showBand(h: *Host, r: geometry.Rect) void {
    const left = h.scale(r.x);
    const top = h.scale(r.y);
    const width = h.scale(r.x + r.width) - left + 1;
    const height = h.scale(r.y + r.height) - top + 1;
    showEdge(h, 0, left, top, width, 1);
    showEdge(h, 1, left, top + height - 1, width, 1);
    showEdge(h, 2, left, top, 1, height);
    showEdge(h, 3, left + width - 1, top, 1, height);
}

pub fn hideBand(h: *Host) void {
    for (h.marks.edges) |edge| _ = win32.ShowWindow(edge, win32.SW_HIDE);
}

fn showEdge(h: *Host, i: usize, x: c_int, y: c_int, width: c_int, height: c_int) void {
    _ = win32.SetWindowPos(h.marks.edges[i], null, x, y, width, height, .{ .SHOWWINDOW = 1, .NOACTIVATE = 1 });
}

/// A message of an edge: the band lets the mouse through to the form
pub fn edgeMessage(hwnd: win32.HWND, message: u32, wparam: win32.WPARAM, lparam: win32.LPARAM) win32.LRESULT {
    if (message == win32.WM_NCHITTEST) return win32.HTTRANSPARENT;
    return win32.DefWindowProcW(hwnd, message, wparam, lparam);
}

/// A message of the marks' window: the marks let the mouse through to the
/// form and draw only within their shape
pub fn overlayMessage(hwnd: win32.HWND, message: u32, wparam: win32.WPARAM, lparam: win32.LPARAM) win32.LRESULT {
    const h = Host.fromWindow(hwnd, message, lparam);
    switch (message) {
        win32.WM_NCHITTEST => return win32.HTTRANSPARENT,
        win32.WM_ERASEBKGND => return 1,
        win32.WM_PAINT => {
            var ps: win32.PAINTSTRUCT = undefined;
            const dc = win32.BeginPaint(hwnd, &ps);
            defer _ = win32.EndPaint(hwnd, &ps);
            if (h) |host| paint(host, dc);
            return 0;
        },
        else => return win32.DefWindowProcW(hwnd, message, wparam, lparam),
    }
}
