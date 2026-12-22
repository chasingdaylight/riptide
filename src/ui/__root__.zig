//! The interface layer, after the RAD Debugger's (docs/design.md, "The
//! interface"; riptide#45)

pub const commands = @import("commands/__root__.zig");
pub const core = @import("core/__root__.zig");
pub const dark_theme = @import("dark_theme.zig");
pub const editor = @import("editor/__root__.zig");
pub const Input = @import("Input.zig");
pub const paint = @import("paint/__root__.zig");
pub const panels = @import("panels/__root__.zig");
pub const widgets = @import("widgets/__root__.zig");

test {
    _ = commands;
    _ = core;
    _ = dark_theme;
    _ = editor;
    _ = paint;
    _ = panels;
    _ = widgets;
    _ = @import("_test/dark_theme.zig");
    _ = @import("_test/input.zig");
}
