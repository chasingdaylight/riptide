//! Git, through the `git` program on `PATH` (#296): read-only commands run
//! as processes, and their output read as plain data.

pub const Query = @import("Query.zig");
pub const blame = @import("blame.zig");
pub const diff = @import("diff.zig");
pub const status = @import("status.zig");
