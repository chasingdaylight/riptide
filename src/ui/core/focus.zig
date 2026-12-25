//! Focus: whether the boxes now built have the hot (keyboard) and active
//! (editing) focus, from the focus stacks, and the focus that boxes which
//! navigate their children keep for them.
//!
//! After `ui_is_focus_hot`, `ui_is_focus_active`,
//! `ui_is_key_auto_focus_active`, `ui_is_key_auto_focus_hot`,
//! `ui_set_auto_focus_active_key` and `ui_set_auto_focus_hot_key`
//! (`src/ui/ui_core.c`), commit d33d0a49 of EpicGames/raddebugger; MIT,
//! Copyright (c) Epic Games Tools.

const key_mod = @import("key.zig");
const stacks = @import("stacks.zig");
const theme = @import("theme.zig");
const Box = @import("Box.zig");
const State = @import("State.zig");

const Key = key_mod.Key;
const flag = Box.flag;

/// The top says `on`, and nothing below it up to a `root` says `off`.
fn focused(s: *const stacks.Stack(theme.FocusKind)) bool {
    if (s.top() != .on) return false;
    var depth: usize = 0;
    while (s.at(depth)) |v| : (depth += 1) {
        switch (v) {
            .root => return true,
            .off => return false,
            .none, .on => {},
        }
    }
    return true;
}

/// `ui_is_focus_hot`
pub fn isFocusHot(self: *const State) bool {
    return focused(&self.stacks.focus_hot);
}

/// `ui_is_focus_active`
pub fn isFocusActive(self: *const State) bool {
    return focused(&self.stacks.focus_active);
}

/// An ancestor of the boxes now built keeps `key` as its active focus
/// (`ui_is_key_auto_focus_active`).
pub fn isKeyAutoFocusActive(self: *const State, key: Key) bool {
    if (key.isZero()) return false;
    var p = self.stacks.parent.top();
    while (p) |b| : (p = b.parent) {
        if (b.has(flag.focus_active) and key.eql(b.default_nav_focus_active_key)) return true;
    }
    return false;
}

/// `ui_is_key_auto_focus_hot`
pub fn isKeyAutoFocusHot(self: *const State, key: Key) bool {
    if (key.isZero()) return false;
    var p = self.stacks.parent.top();
    while (p) |b| : (p = b.parent) {
        if (b.has(flag.focus_hot) and
            ((!b.has(flag.focus_hot_disabled) and key.eql(b.default_nav_focus_hot_key)) or
                key.eql(b.default_nav_focus_active_key))) return true;
    }
    return false;
}

/// The nearest navigating ancestor of the boxes now built.
pub fn navParent(self: *const State) ?*Box {
    var p = self.stacks.parent.top();
    while (p) |b| : (p = b.parent) {
        if (b.has(flag.default_focus_nav)) return b;
    }
    return null;
}

/// `ui_set_auto_focus_active_key`
pub fn setAutoFocusActiveKey(self: *State, key: Key) void {
    if (navParent(self)) |b| b.default_nav_focus_next_active_key = key;
}

/// `ui_set_auto_focus_hot_key`
pub fn setAutoFocusHotKey(self: *State, key: Key) void {
    if (navParent(self)) |b| b.default_nav_focus_next_hot_key = key;
}
