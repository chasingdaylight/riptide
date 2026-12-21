//! The design surface's tab-order mode: each control shows its place in the
//! tab order, and clicks give the controls new places one after another

const App = @import("App.zig");
const order = @import("../designer/order.zig");
const properties = @import("properties.zig");
const surface = @import("surface.zig");

const app = &App.app;

/// Whether the mode is on
pub var on: bool = false;
/// How many controls, from the first, have their new place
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

/// A click on the form, in form pixels: the control there takes the next
/// place, as one step
pub fn click(x: i32, y: i32) error{OutOfMemory}!void {
    const controls = app.session.controls.items;
    const index = order.numberAt(controls, x, y) orelse return;
    // an undo may have taken controls away since
    next = @min(next, controls.len - 1);
    const new = try order.numbered(app.gpa, controls.len, index, next);
    defer app.gpa.free(new);
    try app.session.reorder(new);
    next = order.nextAfter(controls.len, index, next);
    try surface.changed();
}
