//! `run_command`: what menus, the palette and key bindings queue, which
//! runs the command it names with the rest of its parameters.
//!
//! After `RD_CmdKind_RunCommand` (`src/raddbg/raddbg.mdesk`) and its case
//! in `rd_frame` (`src/raddbg/raddbg_core.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. No command
//! here asks for a query, so each runs at once.

const std = @import("std");
const Queue = @import("Queue.zig");
const Spec = @import("Spec.zig");

pub const name = "run_command";

pub const spec: Spec = .{
    .name = name,
    .display_name = "Run Command",
    .description = "Runs a command from the command palette.",
    .search_tags = "help,cmd",
    .list_in_ui = false,
};

/// Queues the command `cmd` names to run next, if `cmd` is `run_command`,
/// so that it runs before what was queued after `cmd` (a bound key before
/// the text typed after it in the same frame; riptide#218); false for
/// another command.
pub fn run(queue: *Queue, cmd: Queue.Cmd) std.mem.Allocator.Error!bool {
    if (!std.mem.eql(u8, cmd.name, name)) return false;
    var regs = cmd.regs;
    regs.cmd_name = "";
    try queue.pushNext(cmd.regs.cmd_name, regs);
    return true;
}
