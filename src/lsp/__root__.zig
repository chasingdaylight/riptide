//! The language server client: a server's process and protocol, the
//! requests waiting for its answers, the changes of a document it is sent,
//! and the protocol's positions in a text buffer.

pub const Move = @import("Move.zig");
pub const Requests = @import("Requests.zig");
pub const Server = @import("Server.zig");
pub const positions = @import("positions.zig");
pub const sync = @import("sync.zig");

test {
    _ = Move;
    _ = Requests;
    _ = Server;
    _ = positions;
    _ = sync;
    _ = @import("_test/positions.zig");
}
