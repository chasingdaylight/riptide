//! Painting the interface: a built box tree drawn into an rgl draw list,
//! as the RAD Debugger draws its windows.

const boxes = @import("boxes.zig");

pub const Settings = boxes.Settings;
pub const drawUi = boxes.drawUi;

test {
    _ = @import("_test/boxes.zig");
}
