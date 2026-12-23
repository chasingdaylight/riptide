//! The coding agents RIPTIDE hosts (#389; "Coding agents" in the design):
//! what goes from the window to an agent's terminal tab, and RIPTIDE's MCP
//! server for them, and Claude Code's `ide` server; and the agents of the
//! Agent Client Protocol in Agent tabs.

pub const reference = @import("reference.zig");
pub const Endpoint = @import("Endpoint.zig");
pub const Mcp = @import("Mcp.zig");
pub const ClaudeIde = @import("ClaudeIde.zig");
pub const ide_tools = @import("ide_tools.zig");
pub const ide_diffs = @import("ide_diffs.zig");
pub const proposal_view = @import("proposal_view.zig");
pub const launch = @import("launch.zig");
pub const tools = @import("tools.zig");
pub const editor_tools = @import("editor_tools.zig");
pub const debug_tools = @import("debug_tools.zig");
pub const Changes = @import("Changes.zig");
pub const changes_view = @import("changes_view.zig");
pub const control_tools = @import("control_tools.zig");
pub const file_writes = @import("file_writes.zig");
pub const acp = @import("acp/__root__.zig");

test {
    _ = reference;
    _ = Mcp;
    _ = ClaudeIde;
    _ = ide_tools;
    _ = ide_diffs;
    _ = launch;
    _ = editor_tools;
    _ = debug_tools;
    _ = control_tools;
    _ = Changes;
    _ = acp;
}
