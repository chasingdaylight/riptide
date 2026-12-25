//! Git, through the `git` program on `PATH` (#296): commands run as
//! processes, and their output read as plain data; those that change the
//! repository are the Git view's (`actions`; #384).

pub const Query = @import("Query.zig");
pub const UnderWay = @import("UnderWay.zig");
pub const actions = @import("actions.zig");
pub const blame = @import("blame.zig");
pub const branches = @import("branches.zig");
pub const diff = @import("diff.zig");
pub const failure = @import("failure.zig");
pub const hunk = @import("hunk.zig");
pub const status = @import("status.zig");
