//! The coding agents of the Agent Client Protocol in Agent tabs (#467;
//! "The Agent Client Protocol, as the other path" in the design).

pub const Agents = @import("Agents.zig");
pub const Connection = @import("Connection.zig");
pub const Profiles = @import("Profiles.zig");
pub const Diffs = @import("Diffs.zig");
pub const commands = @import("commands.zig");
pub const again = @import("again.zig");
pub const attach = @import("attach.zig");
pub const attachments = @import("attachments.zig");
pub const hunks = @import("hunks.zig");
pub const logins = @import("logins.zig");
pub const markdown = @import("markdown.zig");
pub const options = @import("options.zig");
pub const files = @import("files.zig");
pub const rows = @import("rows.zig");
pub const sessions = @import("sessions.zig");
pub const shell = @import("shell.zig");
pub const slash = @import("slash.zig");
pub const terminals = @import("terminals.zig");
pub const view = @import("view.zig");

test {
    _ = Agents;
    _ = Connection;
    _ = Diffs;
    _ = again;
    _ = attach;
    _ = attachments;
    _ = files;
    _ = hunks;
    _ = logins;
    _ = markdown;
    _ = options;
    _ = rows;
    _ = sessions;
    _ = shell;
    _ = slash;
    _ = terminals;
    _ = Profiles;
}
