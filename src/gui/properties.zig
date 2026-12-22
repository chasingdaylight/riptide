//! The properties panel: the name, text, place and handlers of the primary
//! selected control, or the title and size of the form when no control is
//! selected

const std = @import("std");

const App = @import("App.zig");
const Session = @import("../designer/Session.zig");
const kinds = @import("../form/kinds.zig");
const surface = @import("surface.zig");
const win32 = @import("rstd").win32.everything;

const L = win32.L;
const app = &App.app;

const class_name = L("RiptideProperties");

const Field = enum { name, text, x, y, width, height, min_width, min_height, click, change, select };
const field_labels = [_][*:0]const u16{ L("Name"), L("Text"), L("X"), L("Y"), L("Width"), L("Height"), L("Min width"), L("Min height"), L("Click"), L("Change"), L("Select") };
/// The events whose handlers the last fields name, in `Field`'s order
const events = [_]kinds.Event{ .click, .change, .select };
const first_event = @backingInt(Field.click);

var heading: ?win32.HWND = null;
var labels: [field_labels.len]?win32.HWND = @splat(null);
var edits: [field_labels.len]?win32.HWND = @splat(null);
var visible: [field_labels.len]bool = @splat(true);
// set while the panel fills or reads its fields, whose messages then mean nothing
var busy = false;

const row = 28;
const label_width = 64;

pub fn register(instance: ?win32.HINSTANCE) void {
    _ = win32.RegisterClassExW(&std.mem.zeroInit(win32.WNDCLASSEXW, .{
        .cbSize = @sizeOf(win32.WNDCLASSEXW),
        .lpfnWndProc = proc,
        .hInstance = instance,
        .hCursor = win32.LoadCursorW(null, win32.IDC_ARROW),
        .hbrBackground = win32.GetSysColorBrush(win32.COLOR_BTNFACE),
        .lpszClassName = class_name,
    }));
}

/// Makes the panel as a child of the frame
pub fn create(parent: ?win32.HWND) void {
    const panel = win32.CreateWindowExW(win32.WS_EX_CONTROLPARENT, class_name, null, .{ .CHILD = 1, .VISIBLE = 1, .CLIPCHILDREN = 1 }, 0, 0, 0, 0, parent, null, app.instance, null);
    app.properties = panel;
    const child: u32 = @bitCast(win32.WINDOW_STYLE{ .CHILD = 1, .VISIBLE = 1 });
    const tabstop: u32 = @bitCast(win32.WS_TABSTOP);
    heading = make(L("STATIC"), null, child, .{}, 8, 8, 224, 20, 0);
    // placed by `stack` as they are shown
    for (field_labels, 0..) |label, i| {
        labels[i] = make(L("STATIC"), label, child, .{}, 0, 0, 0, 0, 0);
        edits[i] = make(L("EDIT"), null, child | tabstop | win32.ES_AUTOHSCROLL, win32.WS_EX_CLIENTEDGE, 0, 0, 0, 0, i + 1);
    }
}

fn make(class: [*:0]const u16, text: ?[*:0]const u16, style: u32, ex_style: win32.WINDOW_EX_STYLE, x: i32, y: i32, w: i32, h: i32, id: usize) ?win32.HWND {
    const hwnd = win32.CreateWindowExW(ex_style, class, text, @bitCast(style), app.scale(x), app.scale(y), app.scale(w), app.scale(h), app.properties, @ptrFromInt(id), app.instance, null);
    _ = win32.SendMessageW(hwnd, win32.WM_SETFONT, @intFromPtr(app.font), 1);
    return hwnd;
}

/// Fills the panel from what is selected
pub fn refresh() void {
    busy = true;
    defer busy = false;
    const session = &app.session;
    var buf: [128]u8 = undefined;
    if (session.primary()) |index| {
        const control = &session.controls.items[index];
        const info = control.kind.info();
        app.setText(heading, std.mem.print(&buf, "{s} ({s})", .{ control.name, info.label }) catch control.name);
        app.setText(edits[@backingInt(Field.name)], control.name);
        app.setText(edits[@backingInt(Field.text)], control.text);
        setNumber(.x, control.x);
        setNumber(.y, control.y);
        setNumber(.width, control.width);
        setNumber(.height, control.height);
        for (events, first_event..) |event, i| {
            show(i, info.has(event));
            app.setText(edits[i], session.handler(index, event));
        }
    } else {
        app.setText(heading, "Form");
        app.setText(edits[@backingInt(Field.text)], session.form.title);
        setNumber(.width, session.form.width);
        setNumber(.height, session.form.height);
        setNumber(.min_width, session.form.min_width);
        setNumber(.min_height, session.form.min_height);
        for (first_event..field_labels.len) |i| show(i, false);
    }
    // a form has a title and a size alone
    const selected = session.primary() != null;
    for ([_]Field{ .name, .x, .y }) |field| show(@backingInt(field), selected);
    for ([_]Field{ .min_width, .min_height }) |field| show(@backingInt(field), !selected);
    stack();
}

// puts the fields shown one under another, the handlers a little apart
fn stack() void {
    var y: i32 = 36;
    for (labels, edits, visible, 0..) |label, edit, on, i| {
        if (!on) continue;
        if (i == first_event and y > 36) y += 8;
        _ = win32.MoveWindow(label, app.scale(8), app.scale(y + 3), app.scale(label_width), app.scale(20), 1);
        _ = win32.MoveWindow(edit, app.scale(12 + label_width), app.scale(y), app.scale(220 - label_width), app.scale(23), 1);
        y += row;
    }
}

fn show(field: usize, on: bool) void {
    visible[field] = on;
    const how: win32.SHOW_WINDOW_CMD = if (on) win32.SW_SHOW else win32.SW_HIDE;
    _ = win32.ShowWindow(labels[field], how);
    _ = win32.ShowWindow(edits[field], how);
}

fn setNumber(field: Field, value: i32) void {
    var buf: [16]u8 = undefined;
    app.setText(edits[@backingInt(field)], std.mem.print(&buf, "{d}", .{value}) catch "");
}

fn number(field: Field, fallback: i32) i32 {
    var buf: [16:0]u16 = undefined;
    const len: usize = @intCast(win32.GetWindowTextW(edits[@backingInt(field)], &buf, buf.len));
    var ascii: [16]u8 = undefined;
    for (buf[0..len], ascii[0..len]) |wide, *narrow| narrow.* = if (wide < 0x80) @intCast(wide) else '?';
    return std.fmt.parseInt(i32, std.mem.trim(u8, ascii[0..len], " "), 10) catch fallback;
}

/// Takes what the panel's fields say into the form
pub fn apply() void {
    if (busy) return;
    busy = true;
    applyFields() catch app.alert("Out of memory.");
    busy = false;
    surface.rebuild() catch {};
    refresh();
    app.showTitle();
}

// the fields applied together are one step of the history
fn applyFields() error{OutOfMemory}!void {
    try app.session.begin();
    applyEach() catch |err| {
        app.session.end() catch {};
        return err;
    };
    try app.session.end();
}

const bad_name = "a name is letters, digits and underscores, does not begin with a digit, and is no keyword of C or Zig";

fn applyEach() error{OutOfMemory}!void {
    const session = &app.session;
    const index = session.primary();
    const text = try app.getText(edits[@backingInt(Field.text)]);
    defer app.gpa.free(text);
    session.setText(index, text) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        // getText gives UTF-8
        error.InvalidUtf8 => unreachable,
    };
    const i = index orelse {
        try session.resizeForm(number(.width, session.form.width), number(.height, session.form.height));
        return session.setMinSize(number(.min_width, session.form.min_width), number(.min_height, session.form.min_height));
    };
    const name = try app.getText(edits[@backingInt(Field.name)]);
    defer app.gpa.free(name);
    session.rename(i, name) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.BadName => app.alertFmt("\"{s}\" cannot be a name: " ++ bad_name ++ ".", .{name}),
        error.DuplicateName => app.alertFmt("Another control is named \"{s}\".", .{name}),
    };
    const old = Session.rect(&session.controls.items[i]);
    try session.place(i, .{
        .x = number(.x, old.x),
        .y = number(.y, old.y),
        .width = number(.width, old.width),
        .height = number(.height, old.height),
    });
    const info = session.controls.items[i].kind.info();
    for (events, first_event..) |event, field| {
        if (!info.has(event)) continue;
        const function = try app.getText(edits[field]);
        defer app.gpa.free(function);
        session.setHandler(i, event, std.mem.trim(u8, function, " ")) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.BadName => app.alertFmt("\"{s}\" cannot name a function: " ++ bad_name ++ ".", .{function}),
            // the field is hidden then
            error.NoSuchEvent => unreachable,
        };
    }
}

/// Whether `hwnd` is one of the panel's fields
pub fn owns(hwnd: ?win32.HWND) bool {
    return hwnd != null and win32.GetParent(hwnd) == app.properties;
}

fn proc(hwnd: win32.HWND, message: u32, wparam: win32.WPARAM, lparam: win32.LPARAM) callconv(.winapi) win32.LRESULT {
    if (message == win32.WM_COMMAND) {
        const code: u16 = @truncate(wparam >> 16);
        // a field that loses the focus
        if (code == win32.EN_KILLFOCUS) apply();
        return 0;
    }
    return win32.DefWindowProcW(hwnd, message, wparam, lparam);
}
