//! The mouse as a terminal's program asked to be told of it (#382;
//! `rstd.vt.mouse`, libghostty-vt's encoder): presses, releases, drags
//! and moves over the view, and the wheel, written to the shell in place
//! of selecting and scrolling. Shift held selects and scrolls as without
//! them, as Windows Terminal.
// cspell:ignore libghostty
const std = @import("std");
const rstd = @import("rstd");
const ui = @import("../../ui/__root__.zig");
const Terminals = @import("Terminals.zig");

const Allocator = std.mem.Allocator;
const core = ui.core;
const sf = core.signal_flag;
const vt = rstd.vt;
const modifier = core.wm.modifier;
const SignalFlags = core.SignalFlags;

/// Whether the mouse over the view goes to the program now.
pub fn wanted(session: *const Terminals.Session, sig: core.Signal) bool {
    if (session.screen.modes.mouse == .off or !session.running()) return false;
    return sig.event_flags & modifier.shift == 0 and !session.selecting;
}

/// Writes the reports of what `sig` says of the view, the mouse being over
/// the screen's cell `column`, `row`, and `mods` held.
pub fn send(session: *Terminals.Session, sig: core.Signal, column: u16, row: u16, mods: core.wm.Modifiers) Allocator.Error!void {
    const presses = [_]struct { SignalFlags, SignalFlags, vt.mouse.Button }{
        .{ sf.left_pressed, sf.left_released, .left },
        .{ sf.middle_pressed, sf.middle_released, .middle },
        .{ sf.right_pressed, sf.right_released, .right },
    };
    const base: vt.mouse.Event = .{
        .kind = .press,
        .button = .none,
        .column = column,
        .row = row,
        .alt = mods & modifier.alt != 0,
        .ctrl = mods & modifier.ctrl != 0,
    };
    const moved = if (session.mouse_cell) |c| c[0] != column or c[1] != row else true;
    session.mouse_cell = .{ column, row };
    for (presses) |p| {
        if (sig.f & p[0] != 0) {
            session.mouse_held = p[2];
            try write(session, with(base, .press, p[2]));
        }
        if (sig.f & p[1] != 0) {
            session.mouse_held = null;
            try write(session, with(base, .release, p[2]));
        }
    }
    if (moved and sig.f & (sf.left_pressed | sf.middle_pressed | sf.right_pressed) == 0) {
        if (session.mouse_held) |b| {
            try write(session, with(base, .move, b));
        } else if (sig.f & sf.mouse_over != 0) try write(session, with(base, .move, .none));
    }
    // a report a notch of the wheel, three of the interface's steps
    // (`scrollSteps`, 40 of Windows' 120 a notch), down for a positive turn
    const notches: u16 = @intCast(@min((@abs(sig.scroll.y) + 2) / 3, 10));
    for (0..notches) |_| try write(session, with(base, .press, if (sig.scroll.y > 0) .wheel_down else .wheel_up));
}

fn with(e: vt.mouse.Event, kind: vt.mouse.Kind, button: vt.mouse.Button) vt.mouse.Event {
    var out = e;
    out.kind = kind;
    out.button = button;
    return out;
}

fn write(session: *Terminals.Session, ev: vt.mouse.Event) Allocator.Error!void {
    var buf: [128]u8 = undefined;
    const bytes = session.screen.encodeMouse(&buf, ev);
    const p = session.pty orelse return;
    try p.write(bytes);
}
