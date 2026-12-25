//! The interface layer, after the RAD Debugger's (docs/design.md, "The
//! interface"; riptide#45)

pub const commands = @import("commands/__root__.zig");
pub const core = @import("core/__root__.zig");
pub const editor = @import("editor/__root__.zig");
pub const icons = @import("icons/__root__.zig");
pub const Input = @import("Input.zig");
pub const paint = @import("paint/__root__.zig");
pub const panels = @import("panels/__root__.zig");
pub const themes = @import("themes/__root__.zig");
pub const widgets = @import("widgets/__root__.zig");

test {
    _ = commands;
    _ = core;
    _ = editor;
    _ = icons;
    _ = paint;
    _ = panels;
    _ = themes;
    _ = widgets;
    _ = @import("_test/input.zig");
}
