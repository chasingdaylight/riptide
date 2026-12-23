//! The coding agents RIPTIDE hosts (#389; "Coding agents" in the design):
//! what goes from the window to an agent's terminal tab, and RIPTIDE's MCP
//! server for them.

pub const reference = @import("reference.zig");
pub const Endpoint = @import("Endpoint.zig");
pub const Mcp = @import("Mcp.zig");
pub const launch = @import("launch.zig");
pub const tools = @import("tools.zig");

test {
    _ = reference;
    _ = Mcp;
    _ = launch;
}
