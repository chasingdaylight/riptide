//! What the two sides of the line compare before a DLL is gone over to
//! (#785): the hashes of the layouts of what they share (`rstd.layout`).

const std = @import("std");
const layout = @import("rstd").layout;
const line = @import("table.zig");
const Endpoint = @import("../ide/agents/Endpoint.zig");
const Process = @import("../project/Process.zig");
const running = @import("../ide/saved/running.zig");
const Pty = @import("../ide/terminal/Pty.zig");

const Allocator = std.mem.Allocator;

/// The hash of the table, of its data, and of what lasts, which the window
/// starts and the interface uses. It differs from one side to the other
/// when only one of them was built anew after a change of these.
pub fn shared(gpa: Allocator) Allocator.Error!u64 {
    return layout.hashNodes(gpa, &.{
        layout.of(line.Table),
        layout.of(line.Start),
        layout.of(line.Made),
        layout.of(line.Written),
        layout.of(line.Debugger),
        layout.of(Process),
        layout.of(Pty),
        layout.of(Endpoint),
        layout.of(running.Handles),
    });
}
