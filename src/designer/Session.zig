//! A form being edited: its controls, which one is selected, and whether
//! it has changes that are not saved. The window shows it and calls it;
//! nothing here knows of a window.

const std = @import("std");

const Form = @import("../form/Form.zig");
const kinds = @import("../form/kinds.zig");
const geometry = @import("geometry.zig");

const Session = @This();

/// Holds every string of the form; it grows until the session ends
arena: std.heap.ArenaAllocator,
form: Form,
controls: std.ArrayList(Form.Control) = .empty,
selected: ?usize = null,
/// Whether the form differs from its file
dirty: bool = false,

pub const Hit = struct { index: usize, part: geometry.Part };

pub const NameError = error{ BadName, DuplicateName, OutOfMemory };

/// A session on a copy of `form`
pub fn init(gpa: std.mem.Allocator, form: *const Form) error{OutOfMemory}!Session {
    var session: Session = .{ .arena = .init(gpa), .form = form.* };
    errdefer session.deinit();
    const arena = session.arena.allocator();
    session.form.name = try arena.dupe(u8, form.name);
    session.form.title = try arena.dupe(u8, form.title);
    session.form.controls = &.{};
    for (form.controls) |control| {
        var copy = control;
        copy.name = try arena.dupe(u8, control.name);
        copy.text = try arena.dupe(u8, control.text);
        copy.events = try arena.dupe(kinds.Event, control.events);
        try session.controls.append(arena, copy);
    }
    return session;
}

pub fn deinit(session: *Session) void {
    session.arena.deinit();
}

/// The form as it is now; valid until the next change
pub fn current(session: *const Session) Form {
    var form = session.form;
    form.controls = session.controls.items;
    return form;
}

pub fn rect(control: *const Form.Control) geometry.Rect {
    return .{ .x = control.x, .y = control.y, .width = control.width, .height = control.height };
}

/// What is at a point of the form: a handle of the selected control, or
/// else the topmost control there
pub fn hit(session: *const Session, x: i32, y: i32) ?Hit {
    if (session.selected) |index| {
        const r = rect(&session.controls.items[index]);
        for (geometry.handles) |part| {
            if (geometry.handleRect(r, part).contains(x, y)) return .{ .index = index, .part = part };
        }
    }
    var i = session.controls.items.len;
    while (i > 0) {
        i -= 1;
        if (rect(&session.controls.items[i]).contains(x, y)) return .{ .index = i, .part = .body };
    }
    return null;
}

/// Adds a control of `kind` with its top left corner near the point, names
/// it after its kind, selects it and returns its index
pub fn add(session: *Session, kind: kinds.Kind, x: i32, y: i32) error{OutOfMemory}!usize {
    const arena = session.arena.allocator();
    const info = kind.info();
    var n: usize = 1;
    const name = while (true) : (n += 1) {
        const candidate = try arena.print("{t}{d}", .{ kind, n });
        if (session.current().find(candidate) == null) break candidate;
    };
    try session.controls.append(arena, .{
        .kind = kind,
        .name = name,
        .text = if (kind == .textbox or kind == .listbox or kind == .combobox) "" else name,
        .x = clamp(i16, geometry.snap(x)),
        .y = clamp(i16, geometry.snap(y)),
        .width = info.width,
        .height = info.height,
    });
    session.selected = session.controls.items.len - 1;
    session.dirty = true;
    return session.controls.items.len - 1;
}

/// Removes the selected control, if there is one
pub fn removeSelected(session: *Session) void {
    const index = session.selected orelse return;
    _ = session.controls.orderedRemove(index);
    session.selected = null;
    session.dirty = true;
}

/// Puts the control at `index` where `r` says
pub fn place(session: *Session, index: usize, r: geometry.Rect) void {
    const control = &session.controls.items[index];
    const placed: Form.Control = .{
        .kind = control.kind,
        .name = control.name,
        .text = control.text,
        .events = control.events,
        .x = clamp(i16, r.x),
        .y = clamp(i16, r.y),
        .width = clamp(u16, @max(r.width, geometry.min_size)),
        .height = clamp(u16, @max(r.height, geometry.min_size)),
    };
    if (std.meta.eql(placed, control.*)) return;
    control.* = placed;
    session.dirty = true;
}

/// Names the control at `index`, or the form when `index` is null
pub fn rename(session: *Session, index: ?usize, name: []const u8) NameError!void {
    const old = if (index) |i| session.controls.items[i].name else session.form.name;
    if (std.mem.eql(u8, old, name)) return;
    var probe: Form = .{ .name = "A" };
    if (index == null) probe.name = name else probe.controls = &.{.{ .kind = .label, .name = name, .width = 1, .height = 1 }};
    if (probe.problem() != null) return error.BadName;
    const copy = try session.arena.allocator().dupe(u8, name);
    if (index) |i| {
        if (session.current().find(name) != null) return error.DuplicateName;
        session.controls.items[i].name = copy;
    } else session.form.name = copy;
    session.dirty = true;
}

/// Sets the text of the control at `index`, or the form's title when `index` is null
pub fn setText(session: *Session, index: ?usize, text: []const u8) error{ InvalidUtf8, OutOfMemory }!void {
    const target = if (index) |i| &session.controls.items[i].text else &session.form.title;
    if (std.mem.eql(u8, target.*, text)) return;
    if (!std.unicode.utf8ValidateSlice(text)) return error.InvalidUtf8;
    target.* = try session.arena.allocator().dupe(u8, text);
    session.dirty = true;
}

/// Sets the size of the form's client area
pub fn resizeForm(session: *Session, width: i32, height: i32) void {
    const w = clamp(u16, @max(width, geometry.min_size));
    const h = clamp(u16, @max(height, geometry.min_size));
    if (w == session.form.width and h == session.form.height) return;
    session.form.width = w;
    session.form.height = h;
    session.dirty = true;
}

/// Whether the project handles `event` of the control at `index`
pub fn handles(session: *const Session, index: usize, event: kinds.Event) bool {
    return std.mem.findScalar(kinds.Event, session.controls.items[index].events, event) != null;
}

/// Says whether the project handles `event` of the control at `index`.
/// An event the control's kind does not have is left alone.
pub fn setHandled(session: *Session, index: usize, event: kinds.Event, handled: bool) error{OutOfMemory}!void {
    const control = &session.controls.items[index];
    if (control.kind.info().notification(event) == null) return;
    if (session.handles(index, event) == handled) return;
    var events: std.ArrayList(kinds.Event) = .empty;
    const arena = session.arena.allocator();
    for (control.events) |e| {
        if (e != event) try events.append(arena, e);
    }
    if (handled) try events.append(arena, event);
    control.events = events.items;
    session.dirty = true;
}

fn clamp(comptime T: type, value: i32) T {
    return @intCast(std.math.clamp(value, std.math.minInt(T), std.math.maxInt(T)));
}
