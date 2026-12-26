//! What a menu holds, the context menu's or its submenu's: a column of
//! items, which scrolls where it is higher than the window, between two
//! strips with an arrow for what is above and below. The wheel scrolls it,
//! the mouse on a strip does, and the row the keyboard chooses is kept in
//! view. Not the reference's, whose menus are cut.

const base = @import("base.zig");
const anim = @import("anim.zig");
const fnt = @import("rstd").rgl.font.cache;
const key_mod = @import("key.zig");
const size = @import("size.zig");
const theme = @import("theme.zig");
const Box = @import("Box.zig");
const State = @import("State.zig");

const Key = key_mod.Key;
const flag = Box.flag;

/// What one of the two menus keeps from frame to frame.
pub const Items = struct {
    key: Key = .zero,
    /// Whether the last build's items were higher than the window.
    tall: bool = false,
    /// The row the keyboard had chosen when it was last brought into view.
    shown: Key = .zero,
};

/// How fast the mouse on a strip scrolls, in font sizes a second.
const strip_speed = 40;

/// Begins the items under the menu `root`, the top parent.
pub fn begin(self: *State, items: *Items, root: *const Box) fnt.Error!void {
    if (items.tall) try strip(self, items, root, .up_arrow, "###menu_up");
    _ = try self.setNext(.child_layout_axis, .y);
    _ = try self.setNext(.pref_width, .childrenSum(1));
    _ = try self.setNext(.pref_height, if (items.tall) .px(@max(0, self.input.client_rect.size().y - 2 * stripHeight(self)), 1) else .childrenSum(1));
    const scrolls: Box.Flags = if (items.tall) flag.clip | flag.allow_overflow_y | flag.view_scroll_y | flag.view_clamp_y else 0;
    const box = try self.buildBoxFromString(scrolls, "###menu_items");
    if (!items.tall) {
        box.view_off = .zero;
        box.view_off_target = .zero;
    }
    items.key = box.key;
    _ = try self.push(.parent, box);
    _ = try self.spacer(self.em(1, 1));
}

pub fn end(self: *State, items: *Items, root: *const Box) fnt.Error!void {
    _ = try self.spacer(self.em(1, 1));
    const box = self.pop(.parent) orelse @panic("menu ended without its begin");
    if (!items.tall) return;
    _ = self.signalFromBox(box);
    try strip(self, items, root, .down_arrow, "###menu_down");
}

fn stripHeight(self: *const State) f32 {
    return @ceil(self.bottom(.font_size) * 1.5);
}

/// The strip above or below the items, as wide as the menu was.
fn strip(self: *State, items: *const Items, root: *const Box, icon: theme.IconKind, string: []const u8) fnt.Error!void {
    const up = icon == .up_arrow;
    const box = self.boxFromKey(items.key);
    const more = if (box) |b| (if (up) b.view_off_target.y > 0 else b.view_off_target.y < highest(b)) else false;
    _ = try self.setNext(.pref_width, .px(root.rect.size().x, 1));
    _ = try self.setNext(.pref_height, .px(stripHeight(self), 1));
    _ = try self.setNext(.font, self.iconFont());
    _ = try self.setNext(.text_alignment, .center);
    const shown = try self.buildBoxFromString(flag.clickable | flag.focus_nav_skip | flag.draw_text, string);
    if (more) try self.equipDisplayString(shown, self.iconString(icon));
    const sig = self.signalFromBox(shown);
    if (!more or !sig.hovering()) return;
    const b = box orelse return;
    const step = strip_speed * self.bottom(.font_size) * @max(self.animation_dt, 1.0 / 60.0);
    b.view_off_target.y += if (up) -step else step;
    self.is_animating = true;
}

/// The furthest the items `b` scroll.
fn highest(b: *const Box) f32 {
    return @max(0, b.view_bounds.y - b.fixed_size.y);
}

/// Once the menu `root` is laid out: whether its items fit the window,
/// and the row chosen brought into view.
pub fn laidOut(self: *State, items: *Items, root: *const Box) void {
    const b = self.boxFromKey(items.key) orelse return;
    const tall = b.view_bounds.y > self.input.client_rect.size().y;
    if (tall != items.tall) self.is_animating = true;
    items.tall = tall;
    if (!b.has(flag.view_scroll_y)) return;
    const hot = root.default_nav_focus_next_hot_key;
    if (hot.eql(items.shown)) return;
    items.shown = hot;
    const row = self.boxFromKey(hot) orelse return;
    // in the items, whose room the menu's place in the window does not change
    const top = row.rect.min.y - b.rect.min.y + @floor(b.view_off.y);
    const bottom = top + row.rect.size().y;
    const room = b.fixed_size.y;
    const pad = b.font_size;
    const off = &b.view_off_target.y;
    off.* = @max(@min(off.*, top - pad), bottom + pad - room);
    anim.clampView(b);
}
