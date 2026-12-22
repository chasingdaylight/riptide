//! The language server client: a server's process and protocol, and the
//! changes of a document it is sent.

pub const Server = @import("Server.zig");
pub const sync = @import("sync.zig");

test {
    _ = Server;
    _ = sync;
}
