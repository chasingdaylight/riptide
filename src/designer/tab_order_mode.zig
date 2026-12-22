//! Tab-order mode: each control shows its place in the tab order, and
//! clicks give the controls new places one after another
//! (docs/design.md, "Drawing order and tab order").

const std = @import("std");

const Design = @import("Design.zig");
const order = @import("order.zig");

/// Turns the mode on or off; it starts with nothing selected and no new place given.
pub fn toggle(d: *Design) void {
    d.tab_order = !d.tab_order;
    d.tab_next = 0;
    d.session.selectNone();
    d.changed();
}

pub fn leave(d: *Design) void {
    if (d.tab_order) toggle(d);
}

/// Each control's place in the tab order, from 1, allocated with `gpa`.
pub fn places(gpa: std.mem.Allocator, d: *const Design) error{OutOfMemory}![]usize {
    const ids = try d.session.tabOrder(gpa);
    defer gpa.free(ids);
    return order.tabPlaces(gpa, d.session.controls.items, ids);
}

/// A click on the form, in form pixels: the control there takes the next
/// place, as one step. Returns whether one did.
pub fn click(d: *Design, x: i32, y: i32) error{OutOfMemory}!bool {
    const gpa = d.gpa;
    const session = &d.session;
    const controls = session.controls.items;
    const ids = try session.tabOrder(gpa);
    defer gpa.free(ids);
    const at = try order.tabPlaces(gpa, controls, ids);
    defer gpa.free(at);
    const index = order.numberAt(controls, at, x, y) orelse return false;
    if (at[index] == 0) return false;
    const place = at[index] - 1;
    // an undo may have taken controls away since
    d.tab_next = @min(d.tab_next, ids.len - 1);
    const moved = try order.numbered(gpa, ids.len, place, d.tab_next);
    defer gpa.free(moved);
    const new = try gpa.alloc(u32, ids.len);
    defer gpa.free(new);
    for (moved, new) |from, *id| id.* = ids[from];
    try session.setTabOrder(new);
    d.tab_next = order.nextAfter(ids.len, place, d.tab_next);
    return true;
}
