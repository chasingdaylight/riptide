//! The designer: a form being edited, apart from any window

pub const History = @import("History.zig");
pub const Session = @import("Session.zig");
pub const geometry = @import("geometry.zig");

test {
    _ = geometry;
    _ = @import("_test/history.zig");
    _ = @import("_test/session.zig");
    _ = @import("_test/undo.zig");
}
