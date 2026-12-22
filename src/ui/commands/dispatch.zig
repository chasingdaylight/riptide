//! The window's events as commands: a press bound in the key map runs its
//! command, and the text it types is dropped; other text is inserted; the
//! rest passes through as `wm_event`, so that every event reaches the
//! interface in order, through the queue.
//!
//! After the "consume events" part of `rd_frame`
//! (`src/raddbg/raddbg_core.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools; without its window close, menu bar
//! and drag and drop parts and its renames of old command names.

const std = @import("std");
const core = @import("../core/__root__.zig");
const Binding = @import("Binding.zig");
const KeyMap = @import("KeyMap.zig");
const Queue = @import("Queue.zig");
const Regs = @import("Regs.zig");
const run_command = @import("run_command.zig");

const Allocator = std.mem.Allocator;
const EventList = core.EventList;

/// Whether keys that type text run their commands: not while text is
/// being edited (`rd_state->text_edit_mode`), and Return not while it is
/// edited on several lines.
pub const TextHotkeys = struct { all: bool = true, multiline: bool = true };

/// Queues the commands of `events`, which are eaten, with `regs` (the
/// focused panel and tab).
pub fn consume(queue: *Queue, key_map: *const KeyMap, events: *EventList, regs: Regs, text_hotkeys: TextHotkeys) Allocator.Error!void {
    var it = events.next(null);
    while (it) |n| : (it = events.next(n)) {
        var take = false;
        // hotkey presses
        if (n.v.kind == .press) if (n.v.key) |key| {
            const binding: Binding = .{ .key = key, .modifiers = n.v.modifiers };
            if (key_map.commandOf(binding)) |name| {
                const hit = binding.codepoint();
                if (text_hotkeys.all or hit == 0 or (hit == '\n' and text_hotkeys.multiline)) {
                    var r = regs;
                    r.cmd_name = name;
                    try queue.push(run_command.name, r);
                    eatText(events, hit);
                    take = true;
                }
            }
        };
        // text
        if (!take and n.v.kind == .text and (!std.mem.eql(u8, n.v.string, "\n") or !text_hotkeys.multiline)) {
            var r = regs;
            r.string = n.v.string;
            try queue.push("insert_text", r);
            take = true;
        }
        // the rest passes through
        if (!take) {
            var r = regs;
            r.event = n.v;
            try queue.push("wm_event", r);
        }
        events.eat(n);
    }
}

/// Eats the first text event that types `codepoint` (`wm_text`).
fn eatText(events: *EventList, codepoint: u21) void {
    if (codepoint == 0) return;
    var buf: [4]u8 = undefined;
    const len = std.unicode.utf8Encode(codepoint, &buf) catch return;
    var it = events.next(null);
    while (it) |n| : (it = events.next(n)) {
        if (n.v.kind == .text and std.mem.eql(u8, n.v.string, buf[0..len])) {
            events.eat(n);
            return;
        }
    }
}
