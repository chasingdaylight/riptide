//! Panels that split a window, hold tabs and are rearranged by dragging:
//! the RAD Debugger's panel tree and the part of its window frame that
//! builds it (riptide#25).

pub const Panel = @import("Panel.zig");
pub const Tab = Panel.Tab;
pub const Tree = @import("Tree.zig");

test {
    _ = @import("_test/tree.zig");
}
