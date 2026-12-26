//! A menu's submenu: a second menu beside the row of the open context menu
//! that opens it. The mouse on the row opens it, and resting on another
//! closes it; Return, the row's letter or the right arrow opens it and
//! gives it the keyboard, which Escape or the left arrow gives back. Not
//! the reference's, whose menus have none.

const std = @import("std");
const base = @import("base.zig");
const event = @import("event.zig");
const fnt = @import("rstd").rgl.font.cache;
const key_mod = @import("key.zig");
const menu_items = @import("menu_items.zig");
const popup = @import("popup.zig");
const signal = @import("signal.zig");
const Box = @import("Box.zig");
const State = @import("State.zig");

const Key = key_mod.Key;
const flag = Box.flag;

/// How long the mouse rests on another row before the submenu changes, so
/// that it can cross the rows on its way to the submenu.
const rest_us = 150_000;

pub const Submenu = struct {
    root: ?*Box = null,
    /// The one open, zero for none, and the row it is beside.
    key: Key = .zero,
    anchor: Key = .zero,
    /// Whether the keyboard is in it.
    focused: bool = false,
    /// When the open one last changed; the mouse is asked only if it moved
    /// since.
    changed_us: u64 = 0,
    /// The row the keyboard has chosen, if it opens a submenu.
    hot_row: struct { key: Key = .zero, anchor: Key = .zero } = .{},
    items: menu_items.Items = .{},
};

/// Shows the submenu `key` beside the row `anchor`; `focused` gives it the
/// keyboard.
pub fn submenuOpen(self: *State, key: Key, anchor: Key, focused: bool) void {
    const m = &self.submenu;
    m.focused = focused;
    m.changed_us = self.input.now_us;
    self.is_animating = true;
    // back in the menu, the row is the one chosen
    if (focused) if (self.ctx_menu_root) |r| {
        r.default_nav_focus_next_hot_key = anchor;
    };
    if (m.key.eql(key)) return;
    m.key = key;
    m.anchor = anchor;
    m.items = .{};
    if (m.root) |r| {
        r.default_nav_focus_hot_key = .zero;
        r.default_nav_focus_next_hot_key = .zero;
    }
}

pub fn submenuClose(self: *State) void {
    const m = &self.submenu;
    if (!m.key.isZero()) self.is_animating = true;
    m.key = .zero;
    m.focused = false;
    m.changed_us = self.input.now_us;
}

/// At the start of a build, with a menu open: the keys that go in and out
/// of a submenu.
pub fn takeKeys(self: *State) void {
    const m = &self.submenu;
    const hot = m.hot_row;
    m.hot_row = .{};
    if (!self.ctx_menu_open) {
        if (!m.key.isZero()) submenuClose(self);
        return;
    }
    if (m.focused and self.slotPress(.cancel)) submenuClose(self);
    for (self.events.nodes.items) |*n| {
        const dx = n.v.delta_2s32.x;
        if (n.eaten or dx == 0) continue;
        if (m.focused and dx < 0) {
            submenuClose(self);
        } else if (!m.focused and dx > 0 and !hot.key.isZero()) {
            submenuOpen(self, hot.key, hot.anchor, true);
        } else continue;
        self.events.eat(n);
    }
}

/// The row of the open menu with the signal `sig`: opens the submenu
/// `key`, or, null, closes the one of another row as the mouse rests here.
pub fn submenuRow(self: *State, sig: signal.Signal, key: ?Key) void {
    const m = &self.submenu;
    if (key) |k| {
        if (sig.box.has(flag.focus_hot) and !sig.box.has(flag.focus_hot_disabled)) m.hot_row = .{ .key = k, .anchor = sig.box.key };
        if (sig.pressed()) return submenuOpen(self, k, sig.box.key, true);
    }
    if (!sig.hovering() or self.last_time_mousemoved_us <= m.changed_us) return;
    if (m.key.eql(key orelse .zero)) return;
    if (!m.key.isZero() and self.input.now_us -% self.last_time_mousemoved_us < rest_us) {
        self.is_animating = true;
        return;
    }
    if (key) |k| submenuOpen(self, k, sig.box.key, false) else submenuClose(self);
}

pub fn submenuIsOpen(self: *const State, key: Key) bool {
    return self.ctx_menu_open and !self.submenu.key.isZero() and key.eql(self.submenu.key);
}

/// Begins the submenu `key`, after the menu's `endCtxMenu`; true when its
/// items should be built. Call `endSubmenu` only then.
pub fn beginSubmenu(self: *State, key: Key) fnt.Error!bool {
    const root = self.submenu.root orelse return false;
    if (!submenuIsOpen(self, key)) return false;
    try popup.pushMenu(self, root);
    try popup.dress(self, root);
    try menu_items.begin(self, &self.submenu.items, root);
    return true;
}

pub fn endSubmenu(self: *State) fnt.Error!void {
    const m = &self.submenu;
    const root = m.root orelse return;
    try menu_items.end(self, &m.items, root);
    popup.popMenu(self);
    // the keyboard comes in on the first row
    if (!m.focused or !root.default_nav_focus_next_hot_key.isZero()) return;
    var it: ?*Box = root;
    while (it) |b| : (it = b.recDfPre(root).next) {
        if (b == root or !b.has(flag.keyboard_clickable) or b.has(flag.focus_nav_skip) or b.key.isZero()) continue;
        root.default_nav_focus_next_hot_key = b.key;
        self.is_animating = true;
        return;
    }
}

/// Where the submenu of the size `dim` goes: beside its menu at the right,
/// else at the left, else over it, its first item level with its row.
pub fn position(self: *const State, dim: base.PointF32) ?base.PointF32 {
    const row = self.boxFromKey(self.submenu.anchor) orelse return null;
    const menu = self.ctx_menu_root orelse return null;
    const window = self.input.client_rect;
    var x = menu.rect.max.x;
    if (x + dim.x > window.max.x and menu.rect.min.x - dim.x >= window.min.x) x = menu.rect.min.x - dim.x;
    return .{ .x = x, .y = row.rect.min.y - row.font_size };
}
