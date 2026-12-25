//! The question before the window closes while the debugger has live
//! processes (emanspeaks, 2026-12-24; #611): the session ends only when
//! confirmed. After `RD_CmdKind_Exit` (`src/raddbg/raddbg_core.c`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools;
//! where a second Exit there leaves without an answer, here it asks on.

const std = @import("std");
const Frame = @import("Frame.zig");
const popup = @import("popup.zig");
const core = @import("../ui/__root__.zig").core;

const ExitQuestion = @This();

/// How many processes the question asked is about; null while none is.
asked: ?u32 = null,
/// Yes was the answer: the window's next closing goes on.
confirmed: bool = false,

/// The live processes debugged, each session of a debug adapter as one;
/// crash dumps are none.
fn live(fr: *const Frame) u32 {
    return @max(fr.debugger.live(), @as(u32, @intCast(fr.debugger.dap.members.items.len)));
}

/// Whether the window may go on closing; if not, the question is asked.
pub fn mayClose(fr: *Frame) bool {
    const self = &fr.exit_question;
    defer self.confirmed = false;
    const n = live(fr);
    if (self.confirmed or n == 0) return true;
    // another question's keys do not answer this one
    if (self.asked == null) fr.popup_keys.reset();
    self.asked = n;
    return false;
}

/// Asks the question over `window` (from `popup.build`); Yes closes the
/// window.
pub fn build(fr: *Frame, s: *core.State, window: core.Bounds) core.Error!void {
    const n = fr.exit_question.asked orelse return;
    const detail = if (n == 1) "The debugger is still attached to a live process." else "The debugger is still attached to live processes.";
    const answer = try popup.ask(fr, s, "Are you sure you want to exit?", detail, window) orelse return;
    fr.exit_question = .{ .confirmed = answer == .yes };
    if (answer == .yes) fr.exit_requested = true;
}
