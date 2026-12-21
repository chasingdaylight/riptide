//! What `riptide ui` shows: its window frame, its views and its default
//! layout, on the interface layer (`src/ui`).

pub const default_layout = @import("default_layout.zig");
pub const views = @import("views.zig");
pub const Frame = @import("Frame.zig");

test {
    _ = @import("_test/frame.zig");
}
