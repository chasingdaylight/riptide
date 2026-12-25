//! What a command is run with: the panel and tab it is for and its other
//! parameters. A panel, tab or view is named by its ID, 0 for none.
//!
//! After `RD_Regs` (the slots of `RD_RegTable` that the interface library's
//! commands use; `src/raddbg/raddbg.mdesk`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const core = @import("../core/__root__.zig");

const Regs = @This();

panel: u64 = 0,
tab: u64 = 0,
/// The tab a command moves, where the reference names its view.
view: u64 = 0,
prev_tab: u64 = 0,
dst_panel: u64 = 0,
dir2: ?core.Dir2 = null,
string: []const u8 = "",
/// The command `run_command` runs.
cmd_name: []const u8 = "",
/// The window's event `wm_event` passes on (`wm_event`).
event: ?core.Event = null,
/// The box that ran the command, such as the button that opened a lister.
ui_key: core.Key = .zero,
