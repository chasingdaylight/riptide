//! An external debugger through the Debug Adapter Protocol (#261; design,
//! "The Debug Adapter Protocol"): a debug adapter run as a child process,
//! one session of it driven as the engine is, what it says made the
//! engine's events and the views' values.

pub const Adapter = @import("Adapter.zig");
pub const Session = @import("Session.zig");
pub const adapters = @import("adapters.zig");
pub const Values = @import("Values.zig");
pub const Memory = @import("Memory.zig");
pub const breakpoints = @import("breakpoints.zig");

test {
    _ = Session;
    _ = adapters;
}
