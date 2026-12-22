//! The properties panel: the name, text, place, handlers and settings of the
//! primary selected control, or the title, size and handlers of the form when
//! no control is selected

const std = @import("std");

const App = @import("App.zig");
const Session = @import("../designer/Session.zig");
const kinds = @import("../form/kinds.zig");
const surface = @import("surface.zig");
const win32 = @import("rstd").win32.everything;

const L = win32.L;
const app = &App.app;

const class_name = L("RiptideProperties");

const Field = enum { name, text, x, y, width, height, min_width, min_height, click, change, select, double_click, got_focus, lost_focus, load, resize };
const field_labels = texts: {
    // each L() counts against the quota
    @setEvalBranchQuota(10_000);
    break :texts [_][*:0]const u16{ L("Name"), L("Text"), L("X"), L("Y"), L("Width"), L("Height"), L("Min width"), L("Min height"), L("Click"), L("Change"), L("Select"), L("Double click"), L("Got focus"), L("Lost focus"), L("Load"), L("Resize") };
};
/// The events of a control whose handlers the fields from `first_event` name, in `Field`'s order
const events = [_]kinds.Event{ .click, .change, .select, .double_click, .got_focus, .lost_focus };
const first_event = @backingInt(Field.click);
/// The form's events whose handlers the last fields name, in `Field`'s order
const form_events = [_]kinds.FormEvent{ .load, .resize };
const first_form_event = @backingInt(Field.load);
/// In `kinds.Flag`'s order
const flag_labels = [_][*:0]const u16{ L("Disabled"), L("Hidden"), L("Read only"), L("Password"), L("Multiline"), L("Default button"), L("Sorted") };
/// In `kinds.Alignment`'s order
const alignment_labels = [_][*:0]const u16{ L("Left"), L("Center"), L("Right") };
// the IDs of the check boxes, and of the alignment's list
const first_flag_id = 32;
const alignment_id = 48;

var heading: ?win32.HWND = null;
var labels: [field_labels.len]?win32.HWND = @splat(null);
var edits: [field_labels.len]?win32.HWND = @splat(null);
var visible: [field_labels.len]bool = @splat(true);
var boxes: [flag_labels.len]?win32.HWND = @splat(null);
var shown_boxes: [flag_labels.len]bool = @splat(false);
var alignment_label: ?win32.HWND = null;
var alignment_list: ?win32.HWND = null;
var aligns = false;
// set while the panel fills or reads its fields, whose messages then mean nothing
var busy = false;

const row = 28;
const label_width = 76;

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
    const hidden: u32 = @bitCast(win32.WINDOW_STYLE{ .CHILD = 1 });
    for (flag_labels, 0..) |label, i| boxes[i] = make(L("BUTTON"), label, hidden | tabstop | win32.BS_AUTOCHECKBOX, .{}, 0, 0, 0, 0, first_flag_id + i);
    alignment_label = make(L("STATIC"), L("Align"), hidden, .{}, 0, 0, 0, 0, 0);
    alignment_list = make(L("COMBOBOX"), null, hidden | tabstop | win32.CBS_DROPDOWNLIST, .{}, 0, 0, 0, 0, alignment_id);
    for (alignment_labels) |label| _ = win32.SendMessageW(alignment_list, win32.CB_ADDSTRING, 0, @bitCast(@intFromPtr(label)));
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
    const session = &app.design.session;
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
        for (first_form_event..field_labels.len) |i| show(i, false);
        for (boxes, &shown_boxes, 0..) |box, *on, i| {
            const flag = std.enums.values(kinds.Flag)[i];
            on.* = info.hasFlag(flag);
            _ = win32.SendMessageW(box, win32.BM_SETCHECK, @intFromBool(control.flags.contains(flag)), 0);
        }
        aligns = info.aligns;
        _ = win32.SendMessageW(alignment_list, win32.CB_SETCURSEL, @backingInt(control.alignment), 0);
    } else {
        app.setText(heading, "Form");
        app.setText(edits[@backingInt(Field.text)], session.form.title);
        setNumber(.width, session.form.width);
        setNumber(.height, session.form.height);
        setNumber(.min_width, session.form.min_width);
        setNumber(.min_height, session.form.min_height);
        for (first_event..first_form_event) |i| show(i, false);
        for (form_events, first_form_event..) |event, i| {
            show(i, true);
            app.setText(edits[i], session.formHandler(event));
        }
        shown_boxes = @splat(false);
        aligns = false;
    }
    // a form has a title, a size and handlers of its own
    const selected = session.primary() != null;
    for ([_]Field{ .name, .x, .y }) |field| show(@backingInt(field), selected);
    for ([_]Field{ .min_width, .min_height }) |field| show(@backingInt(field), !selected);
    stack();
}

// puts the fields shown one under another, the handlers and settings a little apart
fn stack() void {
    var y: i32 = 36;
    for (labels, edits, visible, 0..) |label, edit, on, i| {
        if (!on) continue;
        if ((i == first_event or i == first_form_event) and y > 36) y += 8;
        place(label, edit, y);
        y += row;
    }
    y += 8;
    showPair(alignment_label, alignment_list, aligns);
    if (aligns) {
        place(alignment_label, alignment_list, y);
        y += row;
    }
    for (boxes, shown_boxes) |box, on| {
        _ = win32.ShowWindow(box, if (on) win32.SW_SHOW else win32.SW_HIDE);
        if (!on) continue;
        _ = win32.MoveWindow(box, app.scale(12 + label_width), app.scale(y), app.scale(220 - label_width), app.scale(20), 1);
        y += 24;
    }
}

fn place(label: ?win32.HWND, field: ?win32.HWND, y: i32) void {
    _ = win32.MoveWindow(label, app.scale(8), app.scale(y + 3), app.scale(label_width), app.scale(20), 1);
    // a drop-down list's height takes in its open list
    const height: i32 = if (field == alignment_list) 120 else 23;
    _ = win32.MoveWindow(field, app.scale(12 + label_width), app.scale(y), app.scale(220 - label_width), app.scale(height), 1);
}

fn show(field: usize, on: bool) void {
    visible[field] = on;
    showPair(labels[field], edits[field], on);
}

fn showPair(a: ?win32.HWND, b: ?win32.HWND, on: bool) void {
    const how: win32.SHOW_WINDOW_CMD = if (on) win32.SW_SHOW else win32.SW_HIDE;
    _ = win32.ShowWindow(a, how);
    _ = win32.ShowWindow(b, how);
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
    app.design.changed();
    if (app.host) |h| surface.show(h) catch {};
    refresh();
    app.showTitle();
}

// the fields applied together are one step of the history
fn applyFields() error{OutOfMemory}!void {
    try app.design.session.begin();
    applyEach() catch |err| {
        app.design.session.end() catch {};
        return err;
    };
    try app.design.session.end();
}

const bad_name = "a name is letters, digits and underscores, does not begin with a digit, and is no keyword of C or Zig";

fn applyEach() error{OutOfMemory}!void {
    const session = &app.design.session;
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
        try session.setMinSize(number(.min_width, session.form.min_width), number(.min_height, session.form.min_height));
        for (form_events, first_form_event..) |event, field| {
            const function = try app.getText(edits[field]);
            defer app.gpa.free(function);
            session.setFormHandler(event, std.mem.trim(u8, function, " ")) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.BadName => app.alertFmt("\"{s}\" cannot name a function: " ++ bad_name ++ ".", .{function}),
            };
        }
        return;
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

// takes a check box's or the alignment's change into the form at once, as one step
fn applySetting(id: usize) void {
    if (busy) return;
    const index = app.design.session.primary() orelse return;
    const done = if (id == alignment_id) alignment: {
        const at = win32.SendMessageW(alignment_list, win32.CB_GETCURSEL, 0, 0);
        if (at < 0 or at >= alignment_labels.len) return;
        break :alignment app.design.session.setAlignment(index, std.enums.values(kinds.Alignment)[@intCast(at)]);
    } else flag: {
        const i = id - first_flag_id;
        const on = win32.SendMessageW(boxes[i], win32.BM_GETCHECK, 0, 0) == @backingInt(win32.BST_CHECKED);
        break :flag app.design.session.setFlag(index, std.enums.values(kinds.Flag)[i], on);
    };
    done catch |err| switch (err) {
        error.OutOfMemory => app.alert("Out of memory."),
        // the box or list is hidden then
        error.NoSuchFlag, error.NoAlignment => {},
    };
    app.design.changed();
    if (app.host) |h| surface.show(h) catch {};
    refresh();
    app.showTitle();
}

/// Whether `hwnd` is one of the panel's fields
pub fn owns(hwnd: ?win32.HWND) bool {
    return hwnd != null and win32.GetParent(hwnd) == app.properties;
}

fn proc(hwnd: win32.HWND, message: u32, wparam: win32.WPARAM, lparam: win32.LPARAM) callconv(.winapi) win32.LRESULT {
    if (message == win32.WM_COMMAND) {
        const code: u16 = @truncate(wparam >> 16);
        const id: u16 = @truncate(wparam);
        const is_box = id >= first_flag_id and id < first_flag_id + flag_labels.len;
        if ((is_box and code == win32.BN_CLICKED) or (id == alignment_id and code == win32.CBN_SELCHANGE)) applySetting(id);
        // a field that loses the focus
        if (code == win32.EN_KILLFOCUS) apply();
        return 0;
    }
    return win32.DefWindowProcW(hwnd, message, wparam, lparam);
}
