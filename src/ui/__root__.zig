//! The interface layer, after the RAD Debugger's (docs/design.md, "The
//! interface"; riptide#45)

pub const core = @import("core/__root__.zig");
pub const draw = @import("draw/__root__.zig");
pub const font = @import("font/__root__.zig");

test {
    _ = core;
    _ = draw;
    _ = font;
}
