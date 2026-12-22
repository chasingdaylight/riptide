//! Moving, sizing, aligning, spacing and removing the session's selected controls

const std = @import("std");

const Form = @import("../../form/Form.zig");
const Session = @import("../Session.zig");
const arrange = @import("../arrange.zig");
const geometry = @import("../geometry.zig");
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

/// Removes the selected controls
pub fn removeSelected(session: *Session) error{OutOfMemory}!void {
    if (session.selection.count() == 0) return;
    try session.mark();
    // highest first, so that each index still names its control
    var doomed: std.ArrayList(usize) = .empty;
    defer doomed.deinit(session.gpa);
    try doomed.appendSlice(session.gpa, session.selection.items.items);
    // a tab control goes with the controls on its pages
    for (session.selection.items.items) |i| {
        if (session.controls.items[i].kind == .tabs) try pages.onPages(session, i, &doomed);
    }
    std.mem.sort(usize, doomed.items, {}, std.sort.desc(usize));
    for (doomed.items, 0..) |i, k| {
        if (k == 0 or doomed.items[k - 1] != i) _ = session.controls.orderedRemove(i);
    }
    session.selection.clear();
    try ordering.keepTabOrder(session);
    try session.commit();
}

/// Moves the selected controls together by `dx` and `dy` pixels
pub fn moveSelected(session: *Session, dx: i32, dy: i32) error{OutOfMemory}!void {
    try session.mark();
    // a tab control takes the controls on its pages along, at any depth
    for (0..session.controls.items.len) |k| {
        if (session.selection.contains(k) or carried(session, k)) moveBy(session, k, dx, dy);
    }
    // and they stay on its pages; the others go on the page they are put on
    for (session.selection.items.items) |i| {
        if (!carried(session, i)) pages.follow(session, i);
    }
    try session.commit();
}

// whether the control at `index` is on a page of a selected tab control, at any depth
fn carried(session: *const Session, index: usize) bool {
    const controls = session.controls.items;
    for (session.selection.items.items) |s| {
        if (controls[s].kind == .tabs and Form.pages.within(controls, index, s)) return true;
    }
    return false;
}

fn moveBy(session: *Session, index: usize, dx: i32, dy: i32) void {
    var r = Session.rect(&session.controls.items[index]);
    r.x += dx;
    r.y += dy;
    _ = put(session, index, r);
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
    try session.mark();
    for (session.selection.items.items) |i| _ = put(session, i, arrange.aligned(Session.rect(&session.controls.items[i]), to, edge));
    try session.commit();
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
    try session.mark();
    for (picked, rects) |i, r| _ = put(session, i, r);
    try session.commit();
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
