//! Taking a window's events out of its list before they become commands.
//!
//! After `wm_key_press` and `wm_text`
//! (`src/window_manager/window_manager.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const core = @import("../core/__root__.zig");

const EventList = core.EventList;

/// Eats the first press of `key` with `modifiers` exactly; whether there
/// was one (`wm_key_press`).
pub fn keyPress(events: *EventList, modifiers: core.wm.Modifiers, key: core.wm.Key) bool {
    var it = events.next(null);
    while (it) |n| : (it = events.next(n)) {
        if (n.v.kind == .press and n.v.key == key and n.v.modifiers == modifiers) {
            events.eat(n);
            return true;
        }
    }
    return false;
}

/// Eats the first text event typing `codepoint`; whether there was one
/// (`wm_text`).
pub fn text(events: *EventList, codepoint: u21) bool {
    if (codepoint == 0) return false;
    var buf: [4]u8 = undefined;
    const len = std.unicode.utf8Encode(codepoint, &buf) catch return false;
    var it = events.next(null);
    while (it) |n| : (it = events.next(n)) {
        if (n.v.kind == .text and std.mem.eql(u8, n.v.string, buf[0..len])) {
            events.eat(n);
            return true;
        }
    }
    return false;
}
