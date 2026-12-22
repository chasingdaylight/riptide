//! The real Win32 controls that show the form's controls on the design
//! surface, one window per control, kept in step with the session: a change
//! moves or retitles the windows it touches and makes or destroys only those
//! of controls added or removed, so that the form does not flicker

const std = @import("std");

const App = @import("App.zig");
const Form = @import("../form/Form.zig");
const kinds = @import("../form/kinds.zig");
const win32 = @import("rstd").win32.everything;

const app = &App.app;

/// A control's window, and what it was made for and shows
const Child = struct {
    id: u32,
    kind: kinds.Kind,
    /// Its window styles, which a change of setting makes anew
    style: u32,
    /// null when the window could not be made
    window: ?win32.HWND,
    /// A copy of the text it shows, allocated with the app's allocator
    text: []u8,
};

/// One per control of the session, in its order
var children: std.ArrayList(Child) = .empty;

/// Makes the windows show the session's controls
pub fn sync() error{OutOfMemory}!void {
    const controls = app.session.controls.items;
    if (same(controls)) {
        for (children.items, controls) |*child, *control| try update(child, control);
        return;
    }
    var next: std.ArrayList(Child) = try .initCapacity(app.gpa, controls.len);
    // the form shows no controls until the next change
    errdefer {
        destroy(next.items);
        next.deinit(app.gpa);
        destroy(children.items);
        children.clearRetainingCapacity();
    }
    for (controls) |*control| {
        if (take(control)) |kept| {
            next.appendAssumeCapacity(kept);
            try update(&next.items[next.items.len - 1], control);
        } else next.appendAssumeCapacity(try make(control));
    }
    destroy(children.items);
    children.deinit(app.gpa);
    children = next;
    stack();
}

/// Frees the list when the window is closed; the controls' windows went with it
pub fn deinit() void {
    for (children.items) |child| app.gpa.free(child.text);
    children.deinit(app.gpa);
    children = .empty;
}

/// Puts the window of the control at `index` where the control is
pub fn move(index: usize) void {
    if (index >= children.items.len) return;
    const window = children.items[index].window orelse return;
    const control = &app.session.controls.items[index];
    _ = win32.MoveWindow(window, app.scale(control.x), app.scale(control.y), app.scale(control.width), app.scale(control.height), 1);
}

// whether the windows are those of `controls`, in their order
fn same(controls: []const Form.Control) bool {
    if (children.items.len != controls.len) return false;
    for (children.items, controls) |*child, *control| {
        if (child.id != control.id or child.kind != control.kind or child.style != styleOf(control) or child.window == null) return false;
    }
    return true;
}

// the window made for `control` before, taken out of the list
fn take(control: *const Form.Control) ?Child {
    for (children.items, 0..) |*child, i| {
        if (child.id == control.id and child.kind == control.kind and child.style == styleOf(control) and child.window != null) return children.swapRemove(i);
    }
    return null;
}

// the designer shows a hidden control all the same
fn styleOf(control: *const Form.Control) u32 {
    return kinds.style(control.kind, control.flags, control.alignment);
}

fn make(control: *const Form.Control) error{OutOfMemory}!Child {
    const info = control.kind.info();
    const style = @as(u32, @bitCast(win32.WINDOW_STYLE{ .CHILD = 1, .VISIBLE = 1, .CLIPSIBLINGS = 1 })) | styleOf(control);
    const class = try app.wide(info.class);
    defer app.gpa.free(class);
    const text = try app.wide(control.text);
    defer app.gpa.free(text);
    const copy = try app.gpa.dupe(u8, control.text);
    errdefer app.gpa.free(copy);
    const window = win32.CreateWindowExW(@bitCast(info.ex_style), class, text, @bitCast(style), app.scale(control.x), app.scale(control.y), app.scale(control.width), app.scale(control.height), app.host, null, app.instance, null);
    if (window) |w| {
        _ = win32.SendMessageW(w, win32.WM_SETFONT, @intFromPtr(app.font), 1);
        _ = win32.SetWindowSubclass(w, passThrough, 1, 0);
    }
    return .{ .id = control.id, .kind = control.kind, .style = styleOf(control), .window = window, .text = copy };
}

// moves the window to the control's place and gives it the control's text
fn update(child: *Child, control: *const Form.Control) error{OutOfMemory}!void {
    const window = child.window orelse return;
    _ = win32.SetWindowPos(window, null, app.scale(control.x), app.scale(control.y), app.scale(control.width), app.scale(control.height), .{ .NOZORDER = 1, .NOACTIVATE = 1 });
    if (std.mem.eql(u8, child.text, control.text)) return;
    const copy = try app.gpa.dupe(u8, control.text);
    errdefer app.gpa.free(copy);
    const text = try app.wide(control.text);
    defer app.gpa.free(text);
    _ = win32.SetWindowTextW(window, text);
    app.gpa.free(child.text);
    child.text = copy;
}

// puts the windows in the controls' order, each over those before it, as
// the form's program draws them and `Session.hit` finds them
fn stack() void {
    var above: ?win32.HWND = null;
    var i = children.items.len;
    while (i > 0) {
        i -= 1;
        const window = children.items[i].window orelse continue;
        _ = win32.SetWindowPos(window, above, 0, 0, 0, 0, .{ .NOMOVE = 1, .NOSIZE = 1, .NOACTIVATE = 1 });
        above = window;
    }
}

fn destroy(list: []const Child) void {
    for (list) |child| {
        if (child.window) |w| _ = win32.DestroyWindow(w);
        app.gpa.free(child.text);
    }
}

// a control on the form lets the mouse through to the form, which edits it
fn passThrough(hwnd: ?win32.HWND, message: u32, wparam: win32.WPARAM, lparam: win32.LPARAM, id: usize, data: usize) callconv(.winapi) win32.LRESULT {
    _ = id;
    _ = data;
    if (message == win32.WM_NCHITTEST) return win32.HTTRANSPARENT;
    return win32.DefSubclassProc(hwnd, message, wparam, lparam);
}
