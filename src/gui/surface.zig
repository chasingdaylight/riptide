//! The design surface: the form drawn as a window, with its controls as
//! real Win32 controls that the mouse selects, moves and sizes

const std = @import("std");

const Form = @import("../form/Form.zig");
const Host = @import("Host.zig");
const Session = @import("../designer/Session.zig");
const controls = @import("controls.zig");
const geometry = @import("../designer/geometry.zig");
const marks = @import("marks.zig");
const line = @import("table.zig");
const page_color = @import("page_color.zig");
const scroll = @import("scroll.zig");
const sizing = @import("sizing.zig");
const tab_order_mode = @import("../designer/tab_order_mode.zig");
const rstd = @import("rstd");
const win32 = rstd.win32.everything;

const L = win32.L;

const surface_class = L("RiptideSurface");
const client_class = L("RiptideFormHost");

// where the form's window is drawn on the surface, and its title bar's height
const margin = 24;
const caption = 30;
// the menu bar's height, under the title bar of a form that has a menu
const menu_bar = 20;

// the height of the title bar and of the menu bar, if the form has one
fn chrome(form: *const Form) i32 {
    return caption + @as(i32, if (form.menu.len != 0) menu_bar else 0);
}

/// A control being dragged: where it and the mouse were at the start
pub const Drag = struct { index: usize, part: geometry.Part, start: geometry.Rect, x: i32, y: i32 };

/// A rubber band drawn from empty form: where it began and where the mouse
/// is, and whether what was selected stays (Shift or Ctrl held)
pub const Band = struct {
    x: i32,
    y: i32,
    to_x: i32,
    to_y: i32,
    keep: bool,

    fn rect(b: Band) geometry.Rect {
        return geometry.span(b.x, b.y, b.to_x, b.to_y);
    }
};

pub fn register(instance: ?win32.HINSTANCE, procedures: *const line.Procedures) void {
    // for the surface's buffer
    _ = win32.BufferedPaintInit();
    _ = win32.RegisterClassExW(&std.mem.zeroInit(win32.WNDCLASSEXW, .{
        .cbSize = @sizeOf(win32.WNDCLASSEXW),
        .lpfnWndProc = procedures.windows.get(.surface),
        .hInstance = instance,
        .hCursor = win32.LoadCursorW(null, win32.IDC_ARROW),
        .lpszClassName = surface_class,
    }));
    _ = win32.RegisterClassExW(&std.mem.zeroInit(win32.WNDCLASSEXW, .{
        .cbSize = @sizeOf(win32.WNDCLASSEXW),
        // a double click on a control opens its handler
        .style = .{ .DBLCLKS = 1 },
        .lpfnWndProc = procedures.windows.get(.form),
        .hInstance = instance,
        // none: the form sets the cursor as the mouse moves
        .hCursor = null,
        .lpszClassName = client_class,
    }));
    marks.register(instance, procedures);
}

/// Lets go of what `register` took, once every surface is gone
pub fn unregister() void {
    _ = win32.BufferedPaintUnInit();
}

/// Makes the surface and the form on it, hidden, as children of the host's parent
pub fn create(h: *Host) void {
    h.surface = win32.CreateWindowExW(.{}, surface_class, null, .{ .CHILD = 1, .CLIPCHILDREN = 1, .CLIPSIBLINGS = 1, .HSCROLL = 1, .VSCROLL = 1 }, 0, 0, 0, 0, h.parent, null, h.instance, h);
    h.client = win32.CreateWindowExW(.{}, client_class, null, .{ .CHILD = 1, .VISIBLE = 1, .CLIPCHILDREN = 1 }, 0, 0, 0, 0, h.surface, null, h.instance, h);
    marks.create(h);
}

/// Shows the form as the session has it now: its size, title and controls
pub fn rebuild(h: *Host) error{OutOfMemory}!void {
    place(h);
    try controls.sync(h);
    invalidate(h);
}

/// Shows the form again if anything but the surface changed it since it was last shown
pub fn show(h: *Host) error{OutOfMemory}!void {
    if (h.seen == h.design.changes) return;
    h.seen = h.design.changes;
    try rebuild(h);
}

// puts the form's window where the surface, scrolled, shows it, and sets
// the scroll bars for its size
fn place(h: *Host) void {
    const form = &h.design.session.form;
    // the form's window with its title bar and the handles that size it, and a margin around
    const across = h.scale(margin + form.width + geometry.handle + margin);
    const down = h.scale(margin + chrome(form) + form.height + geometry.handle + margin);
    _ = scroll.update(h, across, down);
    const left = h.scale(margin) - h.scroll.x;
    const top = h.scale(margin + chrome(form)) - h.scroll.y;
    sizing.place(h, left, top);
    _ = win32.MoveWindow(h.client, left, top, h.scale(form.width), h.scale(form.height), 1);
}

// shows the surface scrolled to where its scroll state has it
fn scrolled(h: *Host) void {
    place(h);
    invalidate(h);
}

// keeps what a drag on the form holds in view as the mouse goes past the
// surface's edge; `p` is a point of the form's window
fn reveal(h: *Host, p: win32.POINT) void {
    var at = p;
    _ = win32.MapWindowPoints(h.client, h.surface, @ptrCast(&at), 1);
    if (scroll.follow(h, at)) scrolled(h);
}

/// Has the surface and the form drawn again
pub fn invalidate(h: *Host) void {
    _ = win32.InvalidateRect(h.surface, null, 0);
    _ = win32.InvalidateRect(h.client, null, 0);
    marks.update(h);
}

/// Whether the mouse is moving or sizing controls, or drawing a band;
/// commands on the selection wait until it is done
pub fn busy(h: *const Host) bool {
    return h.drag != null or h.band != null or sizing.busy(h);
}

/// Ends a drag, as one step, and drops a band, before the form is replaced
pub fn finish(h: *Host) void {
    endDrag(h);
    endBand(h, false);
    if (win32.GetCapture() == h.client) _ = win32.ReleaseCapture();
    if (sizing.end(h)) _ = win32.ReleaseCapture();
    h.design.busy = false;
}

// a drag is one step of the history, which closes when it ends
fn endDrag(h: *Host) void {
    const d = h.drag orelse return;
    h.drag = null;
    // the form before the drag is the history's still, as a step records nothing until it ends
    if (d.part == .body) h.design.askPages(h.design.session.recorded().controls) catch h.alert("Out of memory.");
    h.design.session.end() catch h.alert("Out of memory.");
    h.changed();
}

// a band selects what it touches when the button is let go; `apply` is
// false when the mouse was taken away instead
fn endBand(h: *Host, apply: bool) void {
    const b = h.band orelse return;
    h.band = null;
    if (apply) h.design.session.selectTouching(b.rect(), b.keep) catch h.alert("Out of memory.");
    marks.hideBand(h);
    invalidate(h);
    h.changed();
}

// a press of the button on the form: a control taken hold of, or a band
// begun on empty form. `toggled` is Shift or Ctrl held.
fn press(h: *Host, x: i32, y: i32, toggled: bool) error{OutOfMemory}!void {
    const session = &h.design.session;
    if (session.hit(x, y)) |hit| {
        // a handle sizes its own control alone, which becomes the primary
        const held = try session.click(hit.index, toggled and hit.part == .body);
        if (!held) return;
        try session.begin();
        h.drag = .{ .index = hit.index, .part = hit.part, .start = Session.rect(&session.controls.items[hit.index]), .x = x, .y = y };
    } else {
        if (!toggled) session.selectNone();
        h.band = .{ .x = x, .y = y, .to_x = x, .to_y = y, .keep = toggled };
    }
    _ = win32.SetCapture(h.client);
}

// moves what is held as the mouse moves: the selected controls together
// by the body of one of them, a group box without what lies in it while
// `alone` (Shift held), or one control by a handle
fn follow(h: *Host, d: Drag, x: i32, y: i32, alone: bool) void {
    const session = &h.design.session;
    const r = geometry.drag(d.start, d.part, x - d.x, y - d.y);
    // a move that fails for want of memory is made by the mouse's next one
    if (d.part == .body) {
        session.dragSelected(r.x - d.start.x, r.y - d.start.y, if (alone) .stay else .with) catch {};
        // more than the selected ones may have moved
        for (0..h.children.items.len) |index| controls.move(h, index);
    } else {
        session.place(d.index, r) catch {};
        controls.move(h, d.index);
    }
}

/// Shows the form after a change, and tells the host's owner
pub fn changed(h: *Host) error{OutOfMemory}!void {
    try rebuild(h);
    h.changed();
}

// the mouse pressed on the surface: its view takes the keyboard, which stays
// with the parent window
fn pressed(h: *Host) void {
    h.design.pressed = true;
}

// the surface's background and the form's window: a border, and a title
// bar over the client area, which the form's window covers
fn paintSurface(h: *Host, hwnd: win32.HWND, dc: ?win32.HDC) void {
    var area = std.mem.zeroes(win32.RECT);
    _ = win32.GetClientRect(hwnd, &area);
    _ = win32.FillRect(dc, &area, win32.GetSysColorBrush(win32.COLOR_APPWORKSPACE));
    const form = &h.design.session.form;
    const border = win32.CreateSolidBrush(.rgb(0x70, 0x70, 0x70));
    defer _ = win32.DeleteObject(border);
    const left = h.scale(margin) - h.scroll.x;
    const top = h.scale(margin) - h.scroll.y;
    const right = left + h.scale(form.width);
    const bottom = top + h.scale(chrome(form)) + h.scale(form.height);
    _ = win32.FillRect(dc, &.{ .left = left - 1, .top = top - 1, .right = right + 1, .bottom = bottom + 1 }, border);
    const bar = win32.CreateSolidBrush(.rgb(0xff, 0xff, 0xff));
    defer _ = win32.DeleteObject(bar);
    var title_rect: win32.RECT = .{ .left = left, .top = top, .right = right, .bottom = top + h.scale(caption) };
    _ = win32.FillRect(dc, &title_rect, bar);
    title_rect.left += h.scale(10);
    const title = std.unicode.utf8ToUtf16LeAllocZ(h.gpa, form.title) catch return;
    defer h.gpa.free(title);
    const old = win32.SelectObject(dc, h.font);
    defer _ = win32.SelectObject(dc, old);
    _ = win32.SetBkMode(dc, win32.TRANSPARENT);
    _ = win32.DrawTextW(dc, title.ptr, @intCast(title.len), &title_rect, .{ .SINGLELINE = 1, .VCENTER = 1, .END_ELLIPSIS = 1 });
    paintMenuBar(h, dc, .{ .left = left, .top = top + h.scale(caption), .right = right, .bottom = top + h.scale(chrome(form)) });
    sizing.paint(h, dc);
}

// the menu bar's items, as Windows draws them: their letters underlined
fn paintMenuBar(h: *Host, dc: ?win32.HDC, bar: win32.RECT) void {
    const form = &h.design.session.form;
    if (form.menu.len == 0) return;
    _ = win32.FillRect(dc, &bar, win32.GetSysColorBrush(win32.COLOR_MENU));
    var x = bar.left + h.scale(8);
    for (form.menu) |item| {
        if (item.depth != 0 or x >= bar.right) continue;
        var buf: [rstd.windows.menu.max_label + 1]u16 = undefined;
        const text = rstd.windows.menu.label(&buf, item.text, if (item.letter == 0) null else item.letter) catch continue;
        var r: win32.RECT = .{ .left = x, .top = bar.top, .right = bar.right, .bottom = bar.bottom };
        _ = win32.DrawTextW(dc, text.ptr, @intCast(text.len), &r, .{ .SINGLELINE = 1, .VCENTER = 1, .CALCRECT = 1 });
        r.top = bar.top;
        r.bottom = bar.bottom;
        _ = win32.DrawTextW(dc, text.ptr, @intCast(text.len), &r, .{ .SINGLELINE = 1, .VCENTER = 1 });
        x = r.right + h.scale(14);
    }
}

/// What a message of the surface's window does
pub fn surfaceMessage(hwnd: win32.HWND, message: u32, wparam: win32.WPARAM, lparam: win32.LPARAM) win32.LRESULT {
    const h = Host.fromWindow(hwnd, message, lparam) orelse return win32.DefWindowProcW(hwnd, message, wparam, lparam);
    defer h.design.busy = busy(h);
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
                paintSurface(h, hwnd, target);
                return 0;
            }
            paintSurface(h, hwnd, dc);
            _ = win32.EndBufferedPaint(buffer, 1);
            return 0;
        },
        win32.WM_LBUTTONDOWN => {
            pressed(h);
            // a handle of the form's size
            if (sizing.press(h, win32.pointFromLparam(lparam)) catch false) return 0;
            // beside the form: nothing is selected, and the properties are the form's
            h.design.session.selectNone();
            invalidate(h);
            h.changed();
            return 0;
        },
        win32.WM_MOUSEMOVE => {
            // as on the form, only moves made with the button held
            const keys: win32.MODIFIERKEYS_FLAGS = @bitCast(@as(u32, @truncate(wparam)));
            if (keys.LBUTTON == 0) return 0;
            const p = win32.pointFromLparam(lparam);
            if (sizing.follow(h, p)) {
                rebuild(h) catch {};
                if (scroll.follow(h, p)) scrolled(h);
            }
            return 0;
        },
        win32.WM_LBUTTONUP => {
            if (sizing.end(h)) {
                _ = win32.ReleaseCapture();
                h.changed();
            }
            return 0;
        },
        win32.WM_CAPTURECHANGED => {
            if (sizing.end(h)) h.changed();
            return 0;
        },
        win32.WM_SIZE => {
            scrolled(h);
            return 0;
        },
        win32.WM_HSCROLL, win32.WM_VSCROLL => {
            if (scroll.onBar(h, message == win32.WM_VSCROLL, wparam)) scrolled(h);
            return 0;
        },
        // the form's window passes the wheel up to the surface
        win32.WM_MOUSEWHEEL, win32.WM_MOUSEHWHEEL => {
            const keys: win32.MODIFIERKEYS_FLAGS = @bitCast(@as(u32, @truncate(wparam)));
            if (scroll.onWheel(h, message == win32.WM_MOUSEHWHEEL or keys.SHIFT == 1, wparam)) scrolled(h);
            return 0;
        },
        win32.WM_SETCURSOR => {
            // the form's handles show which way they size it
            if (@as(u16, @truncate(@as(usize, @bitCast(lparam)))) == win32.HTCLIENT) {
                var p: win32.POINT = undefined;
                if (win32.GetCursorPos(&p) != 0 and win32.ScreenToClient(hwnd, &p) != 0) {
                    if (sizing.at(h, p)) |part| {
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

// the tab control on whose page the control in `window` is, when it is drawn on the page
fn tabsBehind(h: *const Host, window: usize) ?win32.HWND {
    const list = h.design.session.controls.items;
    for (h.children.items, 0..) |child, i| {
        if (child.window == null or @intFromPtr(child.window) != window or i >= list.len) continue;
        if (!page_color.shows(child.kind)) return null;
        const tab = Form.pages.tabOf(list, i) orelse return null;
        return if (tab < h.children.items.len) h.children.items[tab].window else null;
    }
    return null;
}

/// What a message of the form's window on the surface does
pub fn clientMessage(hwnd: win32.HWND, message: u32, wparam: win32.WPARAM, lparam: win32.LPARAM) win32.LRESULT {
    const h = Host.fromWindow(hwnd, message, lparam) orelse return win32.DefWindowProcW(hwnd, message, wparam, lparam);
    defer h.design.busy = busy(h);
    const d = h.design;
    switch (message) {
        win32.WM_ERASEBKGND, win32.WM_PRINTCLIENT => {
            const dc: ?win32.HDC = @ptrFromInt(wparam);
            if (page_color.asking(hwnd, dc)) |from| if (tabsBehind(h, @intFromPtr(from))) |tabs| {
                page_color.paint(dc, tabs);
                return 1;
            };
            return if (message == win32.WM_ERASEBKGND) 1 else win32.DefWindowProcW(hwnd, message, wparam, lparam);
        },
        win32.WM_PAINT => {
            // one fill where no control covers the form
            var ps: win32.PAINTSTRUCT = undefined;
            const dc = win32.BeginPaint(hwnd, &ps);
            defer _ = win32.EndPaint(hwnd, &ps);
            _ = win32.FillRect(dc, &ps.rcPaint, win32.GetSysColorBrush(win32.COLOR_BTNFACE));
            return 0;
        },
        win32.WM_CTLCOLORSTATIC, win32.WM_CTLCOLORBTN => {
            const own = win32.DefWindowProcW(hwnd, message, wparam, lparam);
            return if (tabsBehind(h, @bitCast(lparam))) |tabs| page_color.brush(@ptrFromInt(wparam), tabs) else own;
        },
        win32.WM_LBUTTONDOWN, win32.WM_LBUTTONDBLCLK => {
            pressed(h);
            endDrag(h);
            endBand(h, false);
            const p = win32.pointFromLparam(lparam);
            const x = h.unscale(p.x);
            const y = h.unscale(p.y);
            // the first press selected what the second goes to the handler of
            if (message == win32.WM_LBUTTONDBLCLK and !d.tab_order and d.tool == null) {
                d.handler_asked = true;
                h.changed();
                return 0;
            }
            if (d.tab_order) {
                const done = tab_order_mode.click(d, x, y) catch {
                    h.alert("Out of memory.");
                    return 0;
                };
                if (done) changed(h) catch {};
                return 0;
            }
            if (d.tool) |kind| {
                _ = d.session.add(kind, x, y) catch return 0;
                d.askPages(&.{}) catch h.alert("Out of memory.");
                d.tool = null;
                changed(h) catch {};
                return 0;
            }
            // the keys held come with the message, not from the keyboard's state now
            const keys: win32.MODIFIERKEYS_FLAGS = @bitCast(@as(u32, @truncate(wparam)));
            const toggled = keys.SHIFT == 1 or keys.CONTROL == 1;
            // a click on a tab shows its page
            if (d.session.hit(x, y)) |hit| if (controls.tabAt(h, hit.index, p)) |page| {
                d.session.showPage(hit.index, page) catch h.alert("Out of memory.");
                rebuild(h) catch h.alert("Out of memory.");
            };
            press(h, x, y, toggled) catch h.alert("Out of memory.");
            invalidate(h);
            h.changed();
            return 0;
        },
        win32.WM_MOUSEMOVE => {
            const p = win32.pointFromLparam(lparam);
            const x = h.unscale(p.x);
            const y = h.unscale(p.y);
            // a drag or a band follows only moves made with the button held;
            // Windows also sends one when windows change under the mouse
            const keys: win32.MODIFIERKEYS_FLAGS = @bitCast(@as(u32, @truncate(wparam)));
            if (busy(h) and keys.LBUTTON == 0) return 0;
            if (h.drag) |held| {
                follow(h, held, x, y, keys.SHIFT == 1);
                marks.update(h);
                _ = win32.SetCursor(win32.LoadCursorW(null, cursor(held.part)));
                reveal(h, p);
            } else if (h.band) |*b| {
                b.to_x = x;
                b.to_y = y;
                marks.showBand(h, b.rect());
                reveal(h, p);
            } else if (d.tab_order) {
                _ = win32.SetCursor(win32.LoadCursorW(null, win32.IDC_ARROW));
            } else if (d.tool != null) {
                _ = win32.SetCursor(win32.LoadCursorW(null, win32.IDC_CROSS));
            } else {
                const part: ?geometry.Part = if (d.session.hit(x, y)) |hit| hit.part else null;
                _ = win32.SetCursor(win32.LoadCursorW(null, if (part) |held| cursor(held) else win32.IDC_ARROW));
            }
            return 0;
        },
        win32.WM_LBUTTONUP => {
            if (h.drag == null and h.band == null) return 0;
            endDrag(h);
            endBand(h, true);
            _ = win32.ReleaseCapture();
            return 0;
        },
        win32.WM_CAPTURECHANGED => {
            endDrag(h);
            endBand(h, false);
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
