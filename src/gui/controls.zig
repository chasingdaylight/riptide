//! The real Win32 controls that show the form's controls on the design
//! surface, one window per control, kept in step with the session: a change
//! moves or retitles the windows it touches and makes or destroys only those
//! of controls added or removed, so that the form does not flicker

const std = @import("std");

const Form = @import("../form/Form.zig");
const Host = @import("Host.zig");
const images = @import("images.zig");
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
    /// A picture's: a copy of the path of the image it shows, as `text`
    image: []u8 = &.{},
    /// A tab control's: what its tabs show, hashed
    pages: u64 = 0,
    /// A progress bar's or slider's range and value, as a new window has them
    range: [3]i32 = .{ 0, 100, 0 },
};

/// Makes the windows show the session's controls
pub fn sync(h: *Host) error{OutOfMemory}!void {
    const gpa = h.gpa;
    const list = h.design.session.controls.items;
    if (same(h, list)) {
        for (h.children.items, list) |*child, *control| try update(h, child, control);
        try stack(h, false);
        try pages(h);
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
    try stack(h, true);
    try pages(h);
}

/// Gives the tab controls their tabs, each the page the designer shows, and
/// shows the controls on those pages alone; and the ranges their values
fn pages(h: *Host) error{OutOfMemory}!void {
    const session = &h.design.session;
    for (h.children.items, session.controls.items, 0..) |*child, *control, i| {
        const window = child.window orelse continue;
        const r = [3]i32{ control.minimum, control.maximum, control.value };
        if (!std.mem.eql(i32, &r, &child.range)) {
            setRange(window, control.kind, r);
            child.range = r;
        }
        if (control.kind == .tabs) {
            const hash = hashPages(control.pages);
            if (hash != child.pages) {
                _ = win32.SendMessageW(window, win32.TCM_DELETEALLITEMS, 0, 0);
                for (control.pages, 0..) |title, p| {
                    const text = try h.wide(title);
                    defer h.gpa.free(text);
                    var item = std.mem.zeroes(win32.TCITEMW);
                    item.mask = win32.TCIF_TEXT;
                    item.pszText = text.ptr;
                    _ = win32.SendMessageW(window, win32.TCM_INSERTITEMW, p, @bitCast(@intFromPtr(&item)));
                }
                child.pages = hash;
            }
            _ = win32.SendMessageW(window, win32.TCM_SETCURSEL, session.shownPage(i) -| 1, 0);
        }
        _ = win32.ShowWindow(window, if (session.shown(i)) win32.SW_SHOWNA else win32.SW_HIDE);
    }
}

/// The page whose tab the point `p` of the form's window is on, counted
/// from 1, when the control at `index` is a tab control
pub fn tabAt(h: *const Host, index: usize, p: win32.POINT) ?u16 {
    if (index >= h.children.items.len or h.design.session.controls.items[index].kind != .tabs) return null;
    const window = h.children.items[index].window orelse return null;
    var info: win32.TCHITTESTINFO = .{ .pt = p, .flags = .NOWHERE };
    _ = win32.MapWindowPoints(h.client, window, @ptrCast(&info.pt), 1);
    const tab = win32.SendMessageW(window, win32.TCM_HITTEST, 0, @bitCast(@intFromPtr(&info)));
    return if (tab < 0) null else @intCast(tab + 1);
}

/// Gives a progress bar or slider its range and value, as the standard files do
pub fn setRange(window: win32.HWND, kind: kinds.Kind, r: [3]i32) void {
    if (kind == .progressbar) {
        _ = win32.SendMessageW(window, win32.PBM_SETRANGE32, @bitCast(@as(isize, r[0])), r[1]);
        _ = win32.SendMessageW(window, win32.PBM_SETPOS, @bitCast(@as(isize, r[2])), 0);
    } else if (kind == .slider) {
        _ = win32.SendMessageW(window, win32.TBM_SETRANGEMIN, 0, r[0]);
        _ = win32.SendMessageW(window, win32.TBM_SETRANGEMAX, 0, r[1]);
        _ = win32.SendMessageW(window, win32.TBM_SETPOS, 1, r[2]);
    }
}

fn hashPages(titles: []const []const u8) u64 {
    var hash: u64 = titles.len;
    for (titles) |title| hash = hash *% 31 +% std.hash_map.hashString(title);
    // never 0, which a new window's tabs are
    return hash | 1;
}

/// Lets go of the pictures' images, before the windows go
pub fn release(h: *Host) void {
    for (h.children.items) |child| {
        const window = child.window orelse continue;
        if (child.kind.info().shows_image) images.set(window, child.kind, child.image, child.image, null);
    }
}

/// Frees the list once the windows are gone
pub fn deinit(h: *Host) void {
    for (h.children.items) |child| {
        h.gpa.free(child.text);
        h.gpa.free(child.image);
    }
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

// the designer shows a hidden control all the same, and a picture without
// an image as a frame (SS_ETCHEDFRAME)
fn styleOf(control: *const Form.Control) u32 {
    const s = kinds.style(control.kind, control.flags, control.alignment, control.text, control.image);
    if (control.kind == .picture and control.image.len == 0) return (s & ~@as(u32, 0x1F)) | 0x12;
    return s;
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
        _ = win32.SetWindowSubclass(w, passThrough, 1, @intFromBool(control.kind == .groupbox));
    }
    var child: Child = .{ .id = control.id, .kind = control.kind, .style = styleOf(control), .window = window, .text = copy };
    try showImage(h, &child, control);
    return child;
}

// gives a picture's or a button's window the image of its control, loaded
// from its file
fn showImage(h: *Host, child: *Child, control: *const Form.Control) error{OutOfMemory}!void {
    if (!control.kind.info().shows_image) return;
    const window = child.window orelse return;
    const copy = try h.gpa.dupe(u8, control.image);
    errdefer h.gpa.free(copy);
    images.set(window, control.kind, child.image, control.image, try images.load(h.gpa, h.design.sourcePath(), control.image, control.kind, h.scale(control.width), h.scale(control.height), h.dpi));
    h.gpa.free(child.image);
    child.image = copy;
}

// moves the window to the control's place and gives it the control's text
fn update(h: *Host, child: *Child, control: *const Form.Control) error{OutOfMemory}!void {
    const window = child.window orelse return;
    _ = win32.SetWindowPos(window, null, h.scale(control.x), h.scale(control.y), h.scale(control.width), h.scale(control.height), .{ .NOZORDER = 1, .NOACTIVATE = 1 });
    if (!std.mem.eql(u8, child.image, control.image)) try showImage(h, child, control);
    if (std.mem.eql(u8, child.text, control.text)) return;
    const copy = try h.gpa.dupe(u8, control.text);
    errdefer h.gpa.free(copy);
    const text = try h.wide(control.text);
    defer h.gpa.free(text);
    _ = win32.SetWindowTextW(window, text);
    h.gpa.free(child.text);
    child.text = copy;
}

// stacks the windows as `Session.stacking` says, which is how `Session.hit`
// finds them: when the order changed, or always when `made` (new windows)
fn stack(h: *Host, made: bool) error{OutOfMemory}!void {
    const order = try h.design.session.stacking();
    defer h.gpa.free(order);
    const hash = std.hash_map.hashString(std.mem.sliceAsBytes(order));
    if (!made and hash == h.stacked) return;
    h.stacked = hash;
    // null is HWND_TOP
    var above: ?win32.HWND = null;
    for (order) |i| {
        const window = h.children.items[i].window orelse continue;
        _ = win32.SetWindowPos(window, above, 0, 0, 0, 0, .{ .NOMOVE = 1, .NOSIZE = 1, .NOACTIVATE = 1 });
        above = window;
    }
}

fn destroy(h: *Host, list: []const Child) void {
    for (list) |child| {
        if (child.window) |w| {
            if (child.kind.info().shows_image) images.set(w, child.kind, child.image, child.image, null);
            _ = win32.DestroyWindow(w);
        }
        h.gpa.free(child.text);
        h.gpa.free(child.image);
    }
}

// a control on the form lets the mouse through to the form, which edits it;
// `group_box` is 1 for a group box, which draws its frame alone and leaves
// its inside to the form, whose painting the controls are cut out of
fn passThrough(hwnd: ?win32.HWND, message: u32, wparam: win32.WPARAM, lparam: win32.LPARAM, id: usize, group_box: usize) callconv(.winapi) win32.LRESULT {
    _ = id;
    if (message == win32.WM_NCHITTEST) return win32.HTTRANSPARENT;
    if (message == win32.WM_ERASEBKGND and group_box == 1) {
        var area: win32.RECT = undefined;
        _ = win32.GetClientRect(hwnd, &area);
        _ = win32.FillRect(@ptrFromInt(wparam), &area, win32.GetSysColorBrush(win32.COLOR_BTNFACE));
        return 1;
    }
    return win32.DefSubclassProc(hwnd, message, wparam, lparam);
}
