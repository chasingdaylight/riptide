//! The real Win32 controls that show the form's controls on the design
//! surface, one window per control, kept in step with the session: a change
//! moves or retitles the windows it touches and makes or destroys only those
//! of controls added or removed, so that the form does not flicker

const std = @import("std");

const Form = @import("../form/Form.zig");
const Host = @import("Host.zig");
const kinds = @import("../form/kinds.zig");
const win32 = @import("rstd").win32.everything;

/// A control's window, and what it was made for and shows
pub const Child = struct {
    id: u32,
    kind: kinds.Kind,
    /// Its window styles, which a change of setting makes anew
    style: u32,
    /// null when the window could not be made
    window: ?win32.HWND,
    /// A copy of the text it shows, allocated with the host's allocator
    text: []u8,
};

/// Makes the windows show the session's controls
pub fn sync(h: *Host) error{OutOfMemory}!void {
    const gpa = h.gpa;
    const list = h.design.session.controls.items;
    if (same(h, list)) {
        for (h.children.items, list) |*child, *control| try update(h, child, control);
        return;
    }
    var next: std.ArrayList(Child) = try .initCapacity(gpa, list.len);
    // the form shows no controls until the next change
    errdefer {
        destroy(h, next.items);
        next.deinit(gpa);
        destroy(h, h.children.items);
        h.children.clearRetainingCapacity();
    }
    for (list) |*control| {
        if (take(h, control)) |kept| {
            next.appendAssumeCapacity(kept);
            try update(h, &next.items[next.items.len - 1], control);
        } else next.appendAssumeCapacity(try make(h, control));
    }
    destroy(h, h.children.items);
    h.children.deinit(gpa);
    h.children = next;
    stack(h);
}

/// Frees the list once the windows are gone
pub fn deinit(h: *Host) void {
    for (h.children.items) |child| h.gpa.free(child.text);
    h.children.deinit(h.gpa);
    h.children = .empty;
}

/// Puts the window of the control at `index` where the control is
pub fn move(h: *Host, index: usize) void {
    if (index >= h.children.items.len) return;
    const window = h.children.items[index].window orelse return;
    const control = &h.design.session.controls.items[index];
    _ = win32.MoveWindow(window, h.scale(control.x), h.scale(control.y), h.scale(control.width), h.scale(control.height), 1);
}

// whether the windows are those of `list`, in their order
fn same(h: *const Host, list: []const Form.Control) bool {
    if (h.children.items.len != list.len) return false;
    for (h.children.items, list) |*child, *control| {
        if (child.id != control.id or child.kind != control.kind or child.style != styleOf(control) or child.window == null) return false;
    }
    return true;
}

// the window made for `control` before, taken out of the list
fn take(h: *Host, control: *const Form.Control) ?Child {
    for (h.children.items, 0..) |*child, i| {
        if (child.id == control.id and child.kind == control.kind and child.style == styleOf(control) and child.window != null) return h.children.swapRemove(i);
    }
    return null;
}

// the designer shows a hidden control all the same
fn styleOf(control: *const Form.Control) u32 {
    return kinds.style(control.kind, control.flags, control.alignment);
}

fn make(h: *Host, control: *const Form.Control) error{OutOfMemory}!Child {
    const info = control.kind.info();
    const style = @as(u32, @bitCast(win32.WINDOW_STYLE{ .CHILD = 1, .VISIBLE = 1, .CLIPSIBLINGS = 1 })) | styleOf(control);
    const class = try h.wide(info.class);
    defer h.gpa.free(class);
    const text = try h.wide(control.text);
    defer h.gpa.free(text);
    const copy = try h.gpa.dupe(u8, control.text);
    errdefer h.gpa.free(copy);
    const window = win32.CreateWindowExW(@bitCast(info.ex_style), class, text, @bitCast(style), h.scale(control.x), h.scale(control.y), h.scale(control.width), h.scale(control.height), h.client, null, h.instance, null);
    if (window) |w| {
        _ = win32.SendMessageW(w, win32.WM_SETFONT, @intFromPtr(h.font), 1);
        _ = win32.SetWindowSubclass(w, passThrough, 1, 0);
    }
    return .{ .id = control.id, .kind = control.kind, .style = styleOf(control), .window = window, .text = copy };
}

// moves the window to the control's place and gives it the control's text
fn update(h: *Host, child: *Child, control: *const Form.Control) error{OutOfMemory}!void {
    const window = child.window orelse return;
    _ = win32.SetWindowPos(window, null, h.scale(control.x), h.scale(control.y), h.scale(control.width), h.scale(control.height), .{ .NOZORDER = 1, .NOACTIVATE = 1 });
    if (std.mem.eql(u8, child.text, control.text)) return;
    const copy = try h.gpa.dupe(u8, control.text);
    errdefer h.gpa.free(copy);
    const text = try h.wide(control.text);
    defer h.gpa.free(text);
    _ = win32.SetWindowTextW(window, text);
    h.gpa.free(child.text);
    child.text = copy;
}

// puts the windows in the controls' order, each over those before it, as
// the form's program draws them and `Session.hit` finds them
fn stack(h: *Host) void {
    var above: ?win32.HWND = null;
    var i = h.children.items.len;
    while (i > 0) {
        i -= 1;
        const window = h.children.items[i].window orelse continue;
        _ = win32.SetWindowPos(window, above, 0, 0, 0, 0, .{ .NOMOVE = 1, .NOSIZE = 1, .NOACTIVATE = 1 });
        above = window;
    }
}

fn destroy(h: *Host, list: []const Child) void {
    for (list) |child| {
        if (child.window) |w| _ = win32.DestroyWindow(w);
        h.gpa.free(child.text);
    }
}

// a control on the form lets the mouse through to the form, which edits it
fn passThrough(hwnd: ?win32.HWND, message: u32, wparam: win32.WPARAM, lparam: win32.LPARAM, id: usize, data: usize) callconv(.winapi) win32.LRESULT {
    _ = id;
    _ = data;
    if (message == win32.WM_NCHITTEST) return win32.HTTRANSPARENT;
    return win32.DefSubclassProc(hwnd, message, wparam, lparam);
}
