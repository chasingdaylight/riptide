//! A form being edited: its controls, which of them are selected, and the
//! history of its changes, which undoes them and says whether it has any
//! that are not saved. The window shows it and calls it; nothing here
//! knows of a window.

const std = @import("std");

const Form = @import("../form/Form.zig");
const kinds = @import("../form/kinds.zig");
const History = @import("History.zig");
const Selection = @import("Selection.zig");
const arrange = @import("arrange.zig");
const geometry = @import("geometry.zig");

const Session = @This();

gpa: std.mem.Allocator,
/// Holds every string of the form; it grows until the session ends
arena: std.heap.ArenaAllocator,
form: Form,
controls: std.ArrayList(Form.Control) = .empty,
selection: Selection = .{},
history: History = .{},
/// How many steps are open (`begin`); their changes are recorded when the outermost closes
open: u32 = 0,
/// What was selected before the change being made: taken when the
/// outermost step opens, or when a change made outside a step begins
before: std.ArrayList(usize) = .empty,

pub const Hit = struct { index: usize, part: geometry.Part };

pub const NameError = error{ BadName, DuplicateName, OutOfMemory };

/// A session on a copy of `form`, which is taken as its file holds it
pub fn init(gpa: std.mem.Allocator, form: *const Form) error{OutOfMemory}!Session {
    var session: Session = .{ .gpa = gpa, .arena = .init(gpa), .form = form.* };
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
    session.history = try .init(gpa, &session.current());
    return session;
}

pub fn deinit(session: *Session) void {
    session.before.deinit(session.gpa);
    session.selection.deinit(session.gpa);
    session.history.deinit(session.gpa);
    session.arena.deinit();
}

/// Whether the form differs from its file
pub fn dirty(session: *const Session) bool {
    return session.history.dirty() or !session.recorded();
}

/// Notes that the form was written to its file
pub fn markSaved(session: *Session) void {
    session.history.markSaved();
}

/// Opens a step: the changes made until the matching `end` are undone as
/// one (a drag, the fields of the properties applied together). Steps nest.
pub fn begin(session: *Session) error{OutOfMemory}!void {
    try session.mark();
    session.open += 1;
}

/// Closes the step `begin` opened, recording its changes when it is the
/// outermost. Panics when no step is open, which is a bug of the caller.
pub fn end(session: *Session) error{OutOfMemory}!void {
    if (session.open == 0) @panic("Session.end without begin");
    session.open -= 1;
    try session.commit();
}

pub fn canUndo(session: *const Session) bool {
    return session.open == 0 and session.history.canUndo();
}

pub fn canRedo(session: *const Session) bool {
    return session.open == 0 and session.history.canRedo();
}

/// Takes the form back to before its last change. Returns false when
/// there is none, or while a step is open.
pub fn undo(session: *Session) error{OutOfMemory}!bool {
    if (session.open > 0) return false;
    const target = session.history.undo() orelse return false;
    session.restore(target) catch |err| {
        _ = session.history.redo();
        return err;
    };
    return true;
}

/// Makes again the change last undone. Returns false when there is none,
/// or while a step is open.
pub fn redo(session: *Session) error{OutOfMemory}!bool {
    if (session.open > 0) return false;
    const target = session.history.redo() orelse return false;
    session.restore(target) catch |err| {
        _ = session.history.undo();
        return err;
    };
    return true;
}

fn restore(session: *Session, target: History.Target) error{OutOfMemory}!void {
    try session.controls.ensureTotalCapacity(session.arena.allocator(), target.form.controls.len);
    try session.selection.items.ensureTotalCapacity(session.gpa, target.selection.len);
    session.form = target.form.*;
    session.form.controls = &.{};
    session.controls.clearRetainingCapacity();
    session.controls.appendSliceAssumeCapacity(target.form.controls);
    session.selection.clear();
    session.selection.items.appendSliceAssumeCapacity(target.selection);
    session.selection.limit(session.controls.items.len);
}

/// Notes what is selected before a change, unless a step is open, whose
/// start says it
fn mark(session: *Session) error{OutOfMemory}!void {
    if (session.open > 0) return;
    session.before.clearRetainingCapacity();
    try session.before.appendSlice(session.gpa, session.selection.items.items);
}

/// Records the form as a step, unless a step is open or nothing changed
fn commit(session: *Session) error{OutOfMemory}!void {
    if (session.open > 0 or session.recorded()) return;
    const form = session.current();
    try session.history.record(session.gpa, &form, session.before.items, session.selection.items.items);
}

/// Records a change that left the selection as it was
fn commitKept(session: *Session) error{OutOfMemory}!void {
    try session.mark();
    try session.commit();
}

/// Whether the form is as the history's current state has it. Strings
/// are compared by address: a change always makes a new one.
fn recorded(session: *const Session) bool {
    var then = session.history.current().form;
    const now = session.form;
    if (then.controls.len != session.controls.items.len) return false;
    for (then.controls, session.controls.items) |a, b| {
        if (!std.meta.eql(a, b)) return false;
    }
    then.controls = now.controls;
    return std.meta.eql(then, now);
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

/// What is at a point of the form: a handle of a selected control (the
/// primary's first), or else the topmost control there
pub fn hit(session: *const Session, x: i32, y: i32) ?Hit {
    const picked = session.selection.items.items;
    var k = picked.len;
    while (k > 0) {
        k -= 1;
        const r = rect(&session.controls.items[picked[k]]);
        for (geometry.handles) |part| {
            if (geometry.handleRect(r, part).contains(x, y)) return .{ .index = picked[k], .part = part };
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
    try session.mark();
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
    const index = session.controls.items.len - 1;
    try session.selection.only(session.gpa, index);
    try session.commit();
    return index;
}

/// Puts the control at `index` where `r` says
pub fn place(session: *Session, index: usize, r: geometry.Rect) error{OutOfMemory}!void {
    try session.mark();
    if (session.put(index, r)) try session.commit();
}

/// The control the properties show and alignment follows: the one picked last
pub fn primary(session: *const Session) ?usize {
    return session.selection.primary();
}

/// What a click on the control at `index` does to the selection (see
/// `Selection.click`). Returns whether the control is selected after.
pub fn click(session: *Session, index: usize, toggled: bool) error{OutOfMemory}!bool {
    return session.selection.click(session.gpa, index, toggled);
}

pub fn selectNone(session: *Session) void {
    session.selection.clear();
}

/// Selects every control; the last on the form is the primary
pub fn selectAll(session: *Session) error{OutOfMemory}!void {
    const len = session.controls.items.len;
    try session.selection.items.ensureTotalCapacity(session.gpa, len);
    session.selection.clear();
    for (0..len) |i| session.selection.items.appendAssumeCapacity(i);
}

/// Selects the controls that `band` touches, in their order on the form,
/// so that the topmost is the primary. With `keep`, those selected stay.
pub fn selectTouching(session: *Session, band: geometry.Rect, keep: bool) error{OutOfMemory}!void {
    if (!keep) session.selection.clear();
    for (session.controls.items, 0..) |*control, i| {
        if (band.touches(rect(control)) and !session.selection.contains(i)) try session.selection.pick(session.gpa, i);
    }
}

/// Removes the selected controls
pub fn removeSelected(session: *Session) error{OutOfMemory}!void {
    if (session.selection.count() == 0) return;
    try session.mark();
    // highest first, so that each index still names its control
    const doomed = try session.gpa.dupe(usize, session.selection.items.items);
    defer session.gpa.free(doomed);
    std.mem.sort(usize, doomed, {}, std.sort.desc(usize));
    for (doomed) |i| _ = session.controls.orderedRemove(i);
    session.selection.clear();
    try session.commit();
}

/// Moves the selected controls together by `dx` and `dy` pixels
pub fn moveSelected(session: *Session, dx: i32, dy: i32) error{OutOfMemory}!void {
    try session.mark();
    for (session.selection.items.items) |i| {
        var r = rect(&session.controls.items[i]);
        r.x += dx;
        r.y += dy;
        _ = session.put(i, r);
    }
    try session.commit();
}

/// Whether enough controls are selected to align them
pub fn canAlign(session: *const Session) bool {
    return session.selection.count() >= arrange.align_needs;
}

/// Whether enough controls are selected to space them
pub fn canSpace(session: *const Session) bool {
    return session.selection.count() >= arrange.space_needs;
}

/// Lines up `edge` of each selected control with the primary's, as one
/// step. Does nothing when fewer than two are selected.
pub fn alignSelected(session: *Session, edge: arrange.Edge) error{OutOfMemory}!void {
    if (!session.canAlign()) return;
    const lead = session.selection.primary() orelse return;
    const to = rect(&session.controls.items[lead]);
    try session.mark();
    for (session.selection.items.items) |i| _ = session.put(i, arrange.aligned(rect(&session.controls.items[i]), to, edge));
    try session.commit();
}

/// Spaces the selected controls evenly along `axis` (see `arrange.space`),
/// as one step. Does nothing when fewer than three are selected.
pub fn spaceSelected(session: *Session, axis: arrange.Axis) error{OutOfMemory}!void {
    if (!session.canSpace()) return;
    const picked = session.selection.items.items;
    const rects = try session.gpa.alloc(geometry.Rect, picked.len);
    defer session.gpa.free(rects);
    for (picked, rects) |i, *r| r.* = rect(&session.controls.items[i]);
    try arrange.space(session.gpa, rects, axis);
    try session.mark();
    for (picked, rects) |i, r| _ = session.put(i, r);
    try session.commit();
}

/// Sets the control's rectangle, kept within what a form holds. Returns
/// whether it changed.
fn put(session: *Session, index: usize, r: geometry.Rect) bool {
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
    if (std.meta.eql(placed, control.*)) return false;
    control.* = placed;
    return true;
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
    try session.commitKept();
}

/// Sets the text of the control at `index`, or the form's title when `index` is null
pub fn setText(session: *Session, index: ?usize, text: []const u8) error{ InvalidUtf8, OutOfMemory }!void {
    const target = if (index) |i| &session.controls.items[i].text else &session.form.title;
    if (std.mem.eql(u8, target.*, text)) return;
    if (!std.unicode.utf8ValidateSlice(text)) return error.InvalidUtf8;
    target.* = try session.arena.allocator().dupe(u8, text);
    try session.commitKept();
}

/// Sets the size of the form's client area
pub fn resizeForm(session: *Session, width: i32, height: i32) error{OutOfMemory}!void {
    const w = clamp(u16, @max(width, geometry.min_size));
    const h = clamp(u16, @max(height, geometry.min_size));
    if (w == session.form.width and h == session.form.height) return;
    session.form.width = w;
    session.form.height = h;
    try session.commitKept();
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
    try session.commitKept();
}

fn clamp(comptime T: type, value: i32) T {
    return @intCast(std.math.clamp(value, std.math.minInt(T), std.math.maxInt(T)));
}
