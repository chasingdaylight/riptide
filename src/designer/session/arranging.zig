//! Moving, sizing, aligning, spacing and removing the session's selected
//! controls. A group box and a tab control take what lies in them along when
//! they move, go or are copied (`along`).

const std = @import("std");

const Form = @import("../../form/Form.zig");
const Session = @import("../Session.zig");
const arrange = @import("../arrange.zig");
const geometry = @import("../geometry.zig");
const groups = @import("../../form/groups.zig");
const layout = @import("../../form/layout.zig");
const ordering = @import("ordering.zig");
const pages = @import("pages.zig");

/// Puts the control at `index` where `r` says
pub fn place(session: *Session, index: usize, r: geometry.Rect) error{OutOfMemory}!void {
    try session.mark();
    if (put(session, index, r)) try session.commit();
}

/// Keeps each control that sits along the bottom of the form (a status
/// bar) there, across it, at its kind's height, and each docked control
/// where docking puts it at the form's size, as the program shows them
pub fn keepPlaced(session: *Session) void {
    const form = &session.form;
    var room: layout.Rect = .{ .x = 0, .y = 0, .width = form.width, .height = form.height };
    for (session.controls.items) |*c| {
        const info = c.kind.info();
        if (!info.bottom) continue;
        c.height = info.height;
        c.width = form.width;
        c.x = 0;
        c.y = std.math.lossyCast(i16, @as(i32, form.height) - info.height);
        room.height = @max(room.height - info.height, 0);
    }
    for (session.controls.items) |*c| {
        if (c.dock == .none) continue;
        const r = layout.docked(&room, .{ .x = c.x, .y = c.y, .width = c.width, .height = c.height }, c.dock);
        c.x = std.math.lossyCast(i16, r.x);
        c.y = std.math.lossyCast(i16, r.y);
        c.width = std.math.lossyCast(u16, r.width);
        c.height = std.math.lossyCast(u16, r.height);
    }
}

/// What becomes of the controls in a group box: they go where it goes, or stay
pub const Contents = enum { with, stay };

/// The indices of the selected controls and of those they take along when
/// they are removed or copied, in the rows' order: those on the pages of a tab control
/// always go with it, those in a group box as `contents` says. Allocated with `gpa`.
pub fn taken(session: *const Session, gpa: std.mem.Allocator, contents: Contents) error{OutOfMemory}![]usize {
    const holders = try along(session, session.selection.items.items, .{ .boxes = contents == .with, .docked = true });
    defer session.gpa.free(holders);
    var out: std.ArrayList(usize) = .empty;
    errdefer out.deinit(gpa);
    for (holders, 0..) |holder, i| {
        if (holder != null or session.selection.contains(i)) try out.append(gpa, i);
    }
    return out.toOwnedSlice(gpa);
}

/// Removes the selected controls, and with them what `taken` says
pub fn removeSelected(session: *Session, contents: Contents) error{OutOfMemory}!void {
    if (session.selection.count() == 0) return;
    try session.mark();
    const going = try taken(session, session.gpa, contents);
    defer session.gpa.free(going);
    // highest first, so that each index still names its control
    var k = going.len;
    while (k > 0) {
        k -= 1;
        _ = session.controls.orderedRemove(going[k]);
    }
    session.selection.clear();
    try ordering.keepTabOrder(session);
    try session.commit();
}

/// Moves the selected controls together by `dx` and `dy` pixels, with what
/// lies in them
pub fn moveSelected(session: *Session, dx: i32, dy: i32) error{OutOfMemory}!void {
    const holders = try along(session, session.selection.items.items, .{});
    defer session.gpa.free(holders);
    try session.mark();
    moveAll(session, holders, dx, dy);
    try session.commit();
}

/// Within a step, puts the selected controls `dx` and `dy` pixels from where
/// they were when it began, as a drag does; what lies in a group box goes
/// where it goes or is where it was, as `contents` says each time.
pub fn dragSelected(session: *Session, dx: i32, dy: i32, contents: Contents) error{OutOfMemory}!void {
    // from the start each time: what the drag passes over is not taken along
    const start = session.recorded_form.controls;
    if (start.len != session.controls.items.len) @panic("Session.dragSelected: controls were added or removed in the step");
    @memcpy(session.controls.items, start);
    const holders = try along(session, session.selection.items.items, .{ .boxes = contents == .with });
    defer session.gpa.free(holders);
    moveAll(session, holders, dx, dy);
    try session.commit();
}

const Along = struct {
    /// Whether a group box takes what lies in it
    boxes: bool = true,
    /// Whether a docked control does, which docking keeps where it is
    docked: bool = false,
};

// for each control, the one of `picked` that takes it along, the innermost
// it lies in at any depth; null for none. Allocated with the session's allocator.
fn along(session: *const Session, picked: []const usize, how: Along) error{OutOfMemory}![]?usize {
    const controls = session.controls.items;
    const holders = try session.gpa.alloc(?usize, controls.len);
    for (holders, 0..) |*holder, i| {
        holder.* = null;
        var at = i;
        // a loop of pages, which `Form.problem` refuses, ends the walk
        for (controls) |_| {
            at = (if (how.boxes) groups.container(controls, at) else Form.pages.tabOf(controls, at)) orelse break;
            if (!how.docked and controls[at].dock != .none) break;
            if (std.mem.findScalar(usize, picked, at) == null) continue;
            holder.* = at;
            break;
        }
    }
    return holders;
}

// moves the selected controls, and those that go along with them
fn moveAll(session: *Session, holders: []const ?usize, dx: i32, dy: i32) void {
    const controls = session.controls.items;
    for (controls, holders, 0..) |*control, holder, i| {
        if (holder == null and !session.selection.contains(i)) continue;
        moveBy(session, i, Session.rect(control), dx, dy);
    }
    settle(session, session.selection.items.items, holders);
}

/// Puts each of `picked` that none takes along on the page it lies on, and
/// with it what it takes along: `holders` says for each control which takes it, null for none
pub fn settle(session: *Session, picked: []const usize, holders: []const ?usize) void {
    const controls = session.controls.items;
    for (picked) |i| {
        if (holders[i] != null) continue;
        const was = controls[i];
        pages.followBut(session, i, holders);
        if (was.page == controls[i].page and std.mem.eql(u8, was.tab, controls[i].tab)) continue;
        for (controls, 0..) |*control, k| {
            if (!pages.goesWith(holders, k, i)) continue;
            if (control.page != was.page or !std.mem.eql(u8, control.tab, was.tab)) continue;
            control.page = controls[i].page;
            control.tab = controls[i].tab;
        }
    }
}

fn moveBy(session: *Session, index: usize, from: geometry.Rect, dx: i32, dy: i32) void {
    _ = put(session, index, .{ .x = from.x + dx, .y = from.y + dy, .width = from.width, .height = from.height });
}

/// Moves the control at `index` to `x` and `y`, with what lies in it
pub fn moveTo(session: *Session, index: usize, x: i32, y: i32) error{OutOfMemory}!void {
    var r = Session.rect(&session.controls.items[index]);
    r.x = x;
    r.y = y;
    try placeAll(session, &.{index}, &.{r});
}

// puts the controls at `picked` at `rects`, as one step, each taking along
// what lies in it and is not picked itself
fn placeAll(session: *Session, picked: []const usize, rects: []const geometry.Rect) error{OutOfMemory}!void {
    const holders = try along(session, picked, .{});
    defer session.gpa.free(holders);
    try session.mark();
    for (picked, rects) |i, to| {
        const from = Session.rect(&session.controls.items[i]);
        for (holders, 0..) |holder, k| {
            if (holder != i or std.mem.findScalar(usize, picked, k) != null) continue;
            moveBy(session, k, Session.rect(&session.controls.items[k]), to.x - from.x, to.y - from.y);
        }
        _ = put(session, i, to);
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
    const to = Session.rect(&session.controls.items[lead]);
    const picked = session.selection.items.items;
    const rects = try session.gpa.alloc(geometry.Rect, picked.len);
    defer session.gpa.free(rects);
    for (picked, rects) |i, *r| r.* = arrange.aligned(Session.rect(&session.controls.items[i]), to, edge);
    try placeAll(session, picked, rects);
}

/// Spaces the selected controls evenly along `axis` (see `arrange.space`),
/// as one step. Does nothing when fewer than three are selected.
pub fn spaceSelected(session: *Session, axis: arrange.Axis) error{OutOfMemory}!void {
    if (!session.canSpace()) return;
    const picked = session.selection.items.items;
    const rects = try session.gpa.alloc(geometry.Rect, picked.len);
    defer session.gpa.free(rects);
    for (picked, rects) |i, *r| r.* = Session.rect(&session.controls.items[i]);
    try arrange.space(session.gpa, rects, axis);
    try placeAll(session, picked, rects);
}

/// Sets the control's rectangle, kept within what a form holds. Returns
/// whether it changed.
pub fn put(session: *Session, index: usize, r: geometry.Rect) bool {
    const control = &session.controls.items[index];
    var placed = control.*;
    placed.x = std.math.lossyCast(i16, r.x);
    placed.y = std.math.lossyCast(i16, r.y);
    placed.width = std.math.lossyCast(u16, @max(r.width, geometry.min_size));
    placed.height = std.math.lossyCast(u16, @max(r.height, geometry.min_size));
    if (std.meta.eql(placed, control.*)) return false;
    control.* = placed;
    return true;
}
