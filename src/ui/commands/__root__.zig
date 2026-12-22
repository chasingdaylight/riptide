//! Commands: a table of them, their parameters, the queue they wait in
//! until the frame that asked for them is over, and the keys bound to
//! them. Which commands a program has, and its default bindings, are its
//! own; the panels' commands are in `panels.commands`.
//!
//! After the command and key binding parts of the RAD Debugger
//! (`src/raddbg/raddbg.mdesk`, `raddbg_core.h`, `raddbg_core.c`,
//! `src/config/config_bindings.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

pub const Binding = @import("Binding.zig");
pub const controls = @import("controls.zig");
pub const dispatch = @import("dispatch.zig");
pub const KeyMap = @import("KeyMap.zig");
pub const keys = @import("keys.zig");
pub const Queue = @import("Queue.zig");
pub const Cmd = Queue.Cmd;
pub const Regs = @import("Regs.zig");
pub const Spec = @import("Spec.zig");
pub const run_command = @import("run_command.zig");

test {
    _ = @import("_test/queue.zig");
    _ = @import("_test/keys.zig");
    _ = @import("_test/key_map.zig");
    _ = @import("_test/dispatch.zig");
}
