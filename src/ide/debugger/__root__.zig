//! The debugger in the window (#250): the engine as the window runs it,
//! its commands and what its events say, and the stopped thread's place.

pub const commands = @import("commands.zig");
pub const frames = @import("frames.zig");
pub const place = @import("place.zig");
pub const stack_views = @import("stack_views.zig");
pub const Debugger = @import("Debugger.zig");
pub const Engine = @import("Engine.zig");

test {
    _ = @import("_test/debugger.zig");
    _ = @import("_test/stack_views.zig");
}
