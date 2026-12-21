//! The interface layer, after the RAD Debugger's (docs/design.md, "The
//! interface"; riptide#45)

pub const core = @import("core/__root__.zig");
pub const paint = @import("paint/__root__.zig");
pub const widgets = @import("widgets/__root__.zig");

test {
    _ = core;
    _ = paint;
    _ = widgets;
}
