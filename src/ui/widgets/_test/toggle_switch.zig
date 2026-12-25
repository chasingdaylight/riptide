//! Tests: a toggle switch is pressed to flip, and its knob slides over.

const std = @import("std");
const core = @import("../../core/__root__.zig");
const harness = @import("../../core/_test/harness.zig");
const w = @import("../__root__.zig");

const testing = std.testing;
const Harness = harness.Harness;
const Signal = core.Signal;

/// The switch in a row 200 wide and 30 tall.
fn frame(h: *Harness, on: bool) !Signal {
    const ui = try h.begin();
    _ = try ui.push(.font_size, 12);
    defer _ = ui.pop(.font_size);
    _ = try ui.setNext(.pref_width, .px(200, 1));
    _ = try ui.setNext(.pref_height, .px(30, 1));
    _ = try ui.rowBegin();
    const sig = try w.toggleSwitch(ui, on, "switch");
    _ = ui.rowEnd();
    try h.end();
    return sig;
}

test "widgets: a toggle switch is pressed to flip, its knob at the side it is on" {
    var h: Harness = .init(null);
    defer h.deinit();
    var on = false;
    var sig = try frame(&h, on);
    const track = sig.box.rect;
    try testing.expect(track.size().x > 0 and track.size().y > 0);
    // off, the knob's column is first
    const off_knob = (sig.box.first orelse return error.TestUnexpectedResult).next orelse return error.TestUnexpectedResult;
    try testing.expectEqual(track.min.x, off_knob.rect.min.x);

    const c = track.center();
    try h.moveMouse(c.x, c.y);
    _ = try frame(&h, on);
    try h.press(.left);
    sig = try frame(&h, on);
    try testing.expect(sig.pressed());
    on = !on;
    try h.release(.left);
    // the knob slides to the right end
    for (0..60) |_| sig = try frame(&h, on);
    const knob = (sig.box.first orelse return error.TestUnexpectedResult).next orelse return error.TestUnexpectedResult;
    try testing.expectApproxEqAbs(track.max.x, knob.rect.max.x, 1);
}
