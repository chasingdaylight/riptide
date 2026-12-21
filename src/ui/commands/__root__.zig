//! Commands: a table of them, their parameters, and the queue they wait in
//! until the frame that asked for them is over. Which commands a program
//! has is its own; the panels' are in `panels.commands`.
//!
//! After the command parts of the RAD Debugger (`src/raddbg/raddbg.mdesk`,
//! `raddbg_core.h`, `raddbg_core.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

pub const Queue = @import("Queue.zig");
pub const Cmd = Queue.Cmd;
pub const Regs = @import("Regs.zig");
pub const Spec = @import("Spec.zig");
pub const run_command = @import("run_command.zig");

test {
    _ = @import("_test/queue.zig");
}
