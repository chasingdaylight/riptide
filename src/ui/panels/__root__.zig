//! Panels that split a window, hold tabs and are rearranged by dragging:
//! the RAD Debugger's panel tree and the part of its window frame that
//! builds it (riptide#25).

pub const Attention = @import("Attention.zig");
pub const commands = @import("commands.zig");
pub const config = @import("config.zig");
pub const Drag = @import("Drag.zig");
pub const menus = @import("menus.zig");
pub const Frame = @import("Frame.zig");
pub const Panel = @import("Panel.zig");
pub const Saved = @import("Saved.zig");
pub const Tab = Panel.Tab;
pub const TabSettings = @import("TabSettings.zig");
pub const Tree = @import("Tree.zig");
pub const View = @import("View.zig");

test {
    _ = @import("_test/attention.zig");
    _ = @import("_test/tree.zig");
    _ = @import("_test/zoom.zig");
    _ = @import("_test/frame.zig");
    _ = @import("_test/drag.zig");
    _ = @import("_test/config.zig");
    _ = @import("_test/saved.zig");
    _ = @import("_test/tab_settings.zig");
}
