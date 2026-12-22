//! The debugger in the window (#250): the engine as the window runs it,
//! its commands and what its events say, and the stopped thread's place.

pub const commands = @import("commands.zig");
pub const place = @import("place.zig");
pub const Debugger = @import("Debugger.zig");
pub const Engine = @import("Engine.zig");

test {
    _ = @import("_test/debugger.zig");
}
