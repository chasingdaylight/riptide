//! A binding being changed: after its button is clicked, the next key
//! pressed becomes the binding, Escape leaves it as it is, and Delete
//! removes it.
//!
//! After `bind_change_active`, `bind_change_cmd_name` and
//! `bind_change_binding_id` (`RD_State`, `src/raddbg/raddbg_core.h`) and
//! the "bind change" part of `rd_frame` (`src/raddbg/raddbg_core.c`),
//! commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games
//! Tools.

const std = @import("std");
const core = @import("../core/__root__.zig");
const eat = @import("eat.zig");
const Binding = @import("Binding.zig");
const KeyMap = @import("KeyMap.zig");

const Allocator = std.mem.Allocator;
const EventList = core.EventList;

const Rebind = @This();

active: bool = false,
/// The command; a name from the program's table, which outlives this.
name: []const u8 = "",
/// The key map entry changed; null to add one.
index: ?usize = null,

/// Starts changing the binding at `index` of the command `name`, or
/// adding one to it.
pub fn start(self: *Rebind, name: []const u8, index: ?usize) void {
    self.* = .{ .active = true, .name = name, .index = index };
}

/// Whether the binding at `index` of `name` is being changed, or (null) a
/// new one added.
pub fn isFor(self: *const Rebind, name: []const u8, index: ?usize) bool {
    return self.active and std.mem.eql(u8, self.name, name) and self.index == index;
}

/// Takes the keys of `events` for the change while one is active: Escape
/// cancels it, Delete removes the binding, and another key's press, not
/// a mouse button's nor a modifier's alone, becomes it; the events taken
/// are eaten, with the text the press types.
pub fn consume(self: *Rebind, key_map: *KeyMap, events: *EventList) Allocator.Error!void {
    if (!self.active) return;
    if (eat.keyPress(events, 0, .esc)) self.active = false;
    if (eat.keyPress(events, 0, .delete)) {
        if (self.index) |i| if (i < key_map.entries.items.len) key_map.removeAt(i);
        self.active = false;
    }
    if (!self.active) return;
    var it = events.next(null);
    while (it) |n| : (it = events.next(n)) {
        const key = n.v.key orelse continue;
        if (n.v.kind != .press) continue;
        switch (key) {
            .esc, .delete, .left_mouse_button, .right_mouse_button, .middle_mouse_button, .ctrl, .alt, .shift => continue,
            else => {},
        }
        self.active = false;
        const binding: Binding = .{ .key = key, .modifiers = n.v.modifiers };
        if (self.index) |i| {
            if (i < key_map.entries.items.len) key_map.entries.items[i].binding = binding;
        } else try key_map.add(self.name, binding);
        _ = eat.text(events, binding.codepoint());
        events.eat(n);
        return;
    }
}
