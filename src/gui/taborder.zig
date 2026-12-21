//! The design surface's tab-order mode: each control shows its place in the
//! tab order, and clicks give the controls new places one after another

const App = @import("App.zig");
const order = @import("../designer/order.zig");
const properties = @import("properties.zig");
const surface = @import("surface.zig");

const app = &App.app;

/// Whether the mode is on
pub var on: bool = false;
/// How many places of the tab order, from the first, are given in this round
pub var next: usize = 0;

/// Turns the mode on or off; it starts with nothing selected and no new place given
pub fn toggle() void {
    on = !on;
    next = 0;
    app.session.selectNone();
    surface.invalidate();
    properties.refresh();
}

pub fn leave() void {
    if (on) toggle();
}

/// Each control's place in the tab order, from 1, allocated with the app's allocator
pub fn places() error{OutOfMemory}![]usize {
    const ids = try app.session.tabOrder(app.gpa);
    defer app.gpa.free(ids);
    return order.tabPlaces(app.gpa, app.session.controls.items, ids);
}

/// A click on the form, in form pixels: the control there takes the next
/// place, as one step
pub fn click(x: i32, y: i32) error{OutOfMemory}!void {
    const session = &app.session;
    const controls = session.controls.items;
    const ids = try session.tabOrder(app.gpa);
    defer app.gpa.free(ids);
    const at = try order.tabPlaces(app.gpa, controls, ids);
    defer app.gpa.free(at);
    const index = order.numberAt(controls, at, x, y) orelse return;
    if (at[index] == 0) return;
    const place = at[index] - 1;
    // an undo may have taken controls away since
    next = @min(next, ids.len - 1);
    const moved = try order.numbered(app.gpa, ids.len, place, next);
    defer app.gpa.free(moved);
    const new = try app.gpa.alloc(u32, ids.len);
    defer app.gpa.free(new);
    for (moved, new) |from, *id| id.* = ids[from];
    try session.setTabOrder(new);
    next = order.nextAfter(ids.len, place, next);
    try surface.changed();
}
