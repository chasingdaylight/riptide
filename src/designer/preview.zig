//! What the preview of a form is: the window and the controls that the
//! standard files make from it, at a DPI, with no handlers. The window
//! (`src/gui/preview.zig`) makes them as this says.

const std = @import("std");

const Form = @import("../form/Form.zig");
const geometry = @import("geometry.zig");
const groups = @import("../form/groups.zig");
const kinds = @import("../form/kinds.zig");
const layout = @import("../form/layout.zig");

const Allocator = std.mem.Allocator;

const ws_child = 0x40000000;
const ws_visible = 0x10000000;

/// A control's window
pub const Child = struct {
    kind: kinds.Kind,
    class: []const u8,
    text: []const u8,
    /// A picture's image, by its path relative to the form's file
    image: []const u8,
    style: u32,
    ex_style: u32,
    x: i32,
    y: i32,
    width: i32,
    height: i32,
    anchor: kinds.Anchor,
    dock: kinds.Dock,
    hidden: bool,
    /// A tab control's pages' titles
    pages: []const []const u8,
    /// The place of the tab control the control is on a page of, and that
    /// page, counted from 1; the first page is shown
    tab: ?usize,
    page: u16,
    /// The place of the first control of its group, of radio buttons and of
    /// the arrow keys
    group: usize,
    /// A progress bar's or slider's range and value
    range: [3]i32,
};

pub const Plan = struct {
    title: []const u8,
    /// The client area's size, in pixels at the DPI
    width: i32,
    height: i32,
    /// The smallest client area; 0 for no limit
    min_width: i32,
    min_height: i32,
    /// In the table's order, which is the order the windows are made in
    children: []const Child,
    /// The places of the children from the topmost down, as the standard files stack them
    stacking: []const usize,
    /// The places of the children in the order Tab takes them: the tab order, or the table's
    tab_order: []const usize,
    menu: []const Form.menus.Item,
};

/// The preview of `form` at `dpi`, in `arena`
pub fn plan(arena: Allocator, form: *const Form, dpi: u32) Allocator.Error!Plan {
    const children = try arena.alloc(Child, form.controls.len);
    for (form.controls, children, 0..) |*control, *child, i| {
        const info = control.kind.info();
        var style = ws_child | kinds.style(control.kind, control.flags, control.alignment, control.text, control.image);
        const hidden = control.flags.contains(.hidden);
        if (!hidden and onFirstPages(form, i)) style |= ws_visible;
        child.* = .{
            .kind = control.kind,
            .class = info.class,
            // read while the preview is open, whatever the form becomes
            .text = try arena.dupe(u8, control.text),
            .image = try arena.dupe(u8, control.image),
            .style = style,
            .ex_style = info.ex_style,
            .x = geometry.scale(control.x, dpi),
            .y = geometry.scale(control.y, dpi),
            .width = geometry.scale(control.width, dpi),
            .height = geometry.scale(control.height, dpi),
            .anchor = control.anchor,
            .dock = control.dock,
            .hidden = hidden,
            .pages = control.pages,
            .tab = if (control.page == 0) null else form.find(control.tab),
            .page = control.page,
            .group = groups.of(form.controls, i),
            .range = .{ control.minimum, control.maximum, control.value },
        };
    }
    return .{
        .title = form.title,
        .width = geometry.scale(form.width, dpi),
        .height = geometry.scale(form.height, dpi),
        .min_width = geometry.scale(form.min_width, dpi),
        .min_height = geometry.scale(form.min_height, dpi),
        .children = children,
        .stacking = try Form.pages.stack(arena, form.controls),
        .tab_order = try tabOrder(arena, form),
        .menu = form.menu,
    };
}

/// Where the children go in a client area `width` by `height`, above status
/// bars `bottom` high: in `out`, one per child; null for those that stay
/// where they are made (status bars, which place themselves, and the ones
/// neither anchored nor docked)
pub fn layOut(p: *const Plan, width: i32, height: i32, bottom: i32, out: []?layout.Rect) void {
    var room: layout.Rect = .{ .x = 0, .y = 0, .width = width, .height = @max(height - bottom, 0) };
    for (p.children, out) |child, *r| {
        const made: layout.Rect = .{ .x = child.x, .y = child.y, .width = child.width, .height = child.height };
        r.* = if (child.kind.info().bottom or (child.dock == .none and child.anchor.isDefault()))
            null
        else if (child.dock != .none)
            layout.docked(&room, made, child.dock)
        else
            layout.anchored(made, child.anchor, width - p.width, height - p.height);
    }
}

// whether the control at `i` is on no page, or on the first of its tab
// control's, and that on no page or the first of its own, and so on
fn onFirstPages(form: *const Form, i: usize) bool {
    var at = i;
    // a loop of pages ends the walk
    for (form.controls) |_| {
        if (form.controls[at].page > 1) return false;
        at = Form.pages.tabOf(form.controls, at) orelse return true;
    }
    return false;
}

// the places in the table of the controls the tab order names, in its
// order, or the rows' order when the form has none
fn tabOrder(arena: Allocator, form: *const Form) Allocator.Error![]const usize {
    const ids = form.tab_order orelse {
        const places = try arena.alloc(usize, form.controls.len);
        for (places, 0..) |*p, i| p.* = i;
        return places;
    };
    var places: std.ArrayList(usize) = try .initCapacity(arena, ids.len);
    for (ids) |id| {
        for (form.controls, 0..) |*control, i| {
            if (control.id == id) places.appendAssumeCapacity(i);
        }
    }
    return places.items;
}

/// The child Tab, or Shift+Tab when `back`, takes the focus to from the
/// child at `from`, or from none to the first: by the tab order, the next
/// whose place `stops` marks as taking the focus; null when none does
pub fn nextTabStop(order: []const usize, stops: []const bool, from: ?usize, back: bool) ?usize {
    if (order.len == 0) return null;
    var at: usize = if (back) 0 else order.len - 1;
    if (from) |f| {
        for (order, 0..) |place, k| if (place == f) {
            at = k;
        };
    }
    for (0..order.len) |_| {
        at = if (back) (at + order.len - 1) % order.len else (at + 1) % order.len;
        if (order[at] < stops.len and stops[order[at]]) return order[at];
    }
    return null;
}

/// Leaves in `stops`, of each group's radio buttons that are visible and
/// enabled, the one that `checked` marks, or else the first by the tab order,
/// as the standard files' Tab does
pub fn oneRadioStop(children: []const Child, order: []const usize, checked: []const bool, stops: []bool) void {
    for (order, 0..) |place, at| {
        if (children[place].kind != .radio or !stops[place] or checked[place]) continue;
        for (order, 0..) |other, k| {
            if (k == at or children[other].kind != .radio or !stops[other] or children[other].group != children[place].group) continue;
            if (k < at or checked[other]) stops[place] = false;
        }
    }
}

/// The child an arrow key takes the focus to from the child at `from`: the
/// next, or the one before when `back`, of a kind that takes the focus and
/// that `usable` marks as visible and enabled, among the children of its
/// group, going round its ends; from none, in the first child's group. A tab
/// control is passed by, as it would keep the focus. The standard files' `nextGroupItem`.
pub fn nextGroupItem(children: []const Child, usable: []const bool, from: ?usize, back: bool) ?usize {
    const n = children.len;
    if (n == 0) return null;
    const group = children[from orelse 0].group;
    var k = from orelse if (back) 0 else n - 1;
    for (0..n) |_| {
        k = if (back) (k + n - 1) % n else (k + 1) % n;
        if (usable[k] and children[k].group == group and children[k].kind != .tabs and children[k].kind.info().style & kinds.ws_tabstop != 0) return k;
    }
    return null;
}

/// The first label among `children` that `usable` marks as visible and
/// enabled whose `&` letter is `letter`, an ASCII letter in either case;
/// Tab from it is where the letter takes the focus. The standard files'
/// `mnemonic`.
pub fn labelWithLetter(children: []const Child, usable: []const bool, letter: u16) ?usize {
    for (children, usable, 0..) |child, ok, i| {
        if (child.kind == .label and ok and hasLetter(child.text, letter)) return i;
    }
    return null;
}

// whether the first `&` letter of `text`, not one of `&&`, is `letter`
fn hasLetter(text: []const u8, letter: u16) bool {
    var i: usize = 0;
    while (i + 1 < text.len) : (i += 1) {
        if (text[i] != '&') continue;
        if (text[i + 1] == '&') {
            i += 1;
            continue;
        }
        const len = std.unicode.utf8ByteSequenceLength(text[i + 1]) catch return false;
        if (i + 1 + len > text.len) return false;
        const c = std.unicode.utf8Decode(text[i + 1 ..][0..len]) catch return false;
        if (c < 0x80 and letter < 0x80) return std.ascii.toLower(@intCast(c)) == std.ascii.toLower(@intCast(letter));
        return c == letter;
    }
    return false;
}
