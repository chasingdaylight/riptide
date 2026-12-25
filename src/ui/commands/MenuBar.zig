//! The menu bar's keyboard state: Alt pressed and released alone focuses
//! the menu bar, or leaves it, as in other Windows programs; while Alt is
//! held or the bar is focused, the menus' letters are underlined, and the
//! panels and floating views lose the focus meanwhile.
//!
//! After `menu_bar_focused`, `menu_bar_focused_on_press`,
//! `menu_bar_key_held` and `menu_bar_focus_press_started` of
//! `RD_WindowState` (`src/raddbg/raddbg_core.h`), and the "try menu bar
//! operations" part of `rd_frame` with the parts of its hotkey and text
//! events that touch them (`src/raddbg/raddbg_core.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. Its setting
//! `focus_menu_bar_with_alt` is on, as by default.

const core = @import("../core/__root__.zig");
const KeyMap = @import("KeyMap.zig");

const EventList = core.EventList;
const wm = core.wm;

const MenuBar = @This();

focused: bool = false,
focused_on_press: bool = false,
key_held: bool = false,
focus_press_started: bool = false,

/// Takes the events of `events` that work the menu bar, before the others
/// become commands: Alt's press and release, and Escape while the bar is
/// focused and no menu is open. A bound key pressed with Alt, a function
/// key that is not bound, text typed with Alt or a mouse button keeps Alt's
/// release from focusing the bar.
pub fn consume(self: *MenuBar, events: *EventList, key_map: *const KeyMap, window_focused: bool, any_menu_open: bool) void {
    if (!window_focused) {
        self.key_held = false;
        self.focus_press_started = false;
        return;
    }
    var it = events.next(null);
    while (it) |n| : (it = events.next(n)) {
        const e = n.v;
        const alone = e.key == .alt and e.modifiers == 0 and !e.is_repeat;
        var take = false;
        if (alone and e.kind == .press) {
            take = true;
            self.focused_on_press = self.focused;
            self.key_held = true;
            self.focus_press_started = true;
        }
        if (alone and e.kind == .release) {
            take = true;
            self.key_held = false;
        }
        if (self.focused and alone and e.kind == .press) {
            self.focused = false;
        } else if (self.focus_press_started and !self.focused and alone and e.kind == .release) {
            self.focused = !self.focused_on_press;
            self.focus_press_started = false;
        } else if (e.kind == .press and e.key == .esc and self.focused and !any_menu_open) {
            take = true;
            self.focused = false;
        }
        if (take) {
            events.eat(n);
            continue;
        }
        // what keeps Alt's release from focusing the bar
        if (e.kind == .press) if (e.key) |key| {
            const bound = key_map.commandOf(.{ .key = key, .modifiers = e.modifiers }) != null;
            const function = @backingInt(key) >= @backingInt(wm.Key.f1) and @backingInt(key) <= @backingInt(wm.Key.f19);
            if ((bound and e.modifiers & wm.modifier.alt != 0) or (!bound and function)) self.focus_press_started = false;
        };
        if (e.kind == .text and e.modifiers & wm.modifier.alt != 0) self.focus_press_started = false;
        // nor a mouse button pressed meanwhile
        if (e.kind == .press and core.MouseButton.fromKey(e.key) != null) self.focus_press_started = false;
    }
}

/// Leaves the bar, as a command run from a menu or one that focuses a
/// panel does.
pub fn leave(self: *MenuBar) void {
    self.focused = false;
}

/// Whether the menus' letters are underlined: Alt is held or the bar
/// focused, and no menu is open.
pub fn showsLetters(self: *const MenuBar, any_menu_open: bool) bool {
    return (self.key_held or self.focused) and !any_menu_open;
}
