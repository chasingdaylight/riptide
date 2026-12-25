//! What the menu editor does to a form's menu: each change makes a new list
//! of items (`Form.menu`), leaving the old one as it was for the history.

const std = @import("std");

const menu = @import("../form/menu.zig");

const Item = menu.Item;

/// A changed menu, and the index of the item to select in it
pub const Edited = struct { items: []const Item, index: ?usize };

/// What keeps a change from being made
pub const EditError = error{ NothingThere, NoRoom, OutOfMemory };

/// What a new item is
pub const New = enum {
    /// an item after the selected one, at its level
    item,
    separator,
    /// an item at the end of the selected one's submenu
    sub_item,
};

/// `items` with their strings copied into `arena`
pub fn copy(arena: std.mem.Allocator, items: []const Item) error{OutOfMemory}![]const Item {
    const out = try arena.alloc(Item, items.len);
    for (items, out) |item, *o| {
        o.* = item;
        o.text = try arena.dupe(u8, item.text);
        o.click = try arena.dupe(u8, item.click);
    }
    return out;
}

/// A new item with the ID `id`, after the selected one and its submenu, or
/// at the end of the menu bar when none is selected
pub fn add(arena: std.mem.Allocator, items: []const Item, selected: ?usize, what: New, id: u32) EditError!Edited {
    if (items.len >= menu.max_items) return error.NoRoom;
    var at = items.len;
    var depth: u8 = 0;
    if (selected) |i| {
        if (i >= items.len) return error.NothingThere;
        at = menu.after(items, i);
        depth = items[i].depth;
        if (what == .sub_item) {
            // a separator opens nothing, nor does a command
            if (items[i].separator or menu.command(&items[i]) or depth == menu.max_depth) return error.NoRoom;
            depth += 1;
        }
    } else if (what == .sub_item) return error.NothingThere;
    const item: Item = if (what == .separator) .{ .id = id, .depth = depth, .separator = true } else .{ .id = id, .depth = depth, .text = "Item" };
    const out = try arena.alloc(Item, items.len + 1);
    @memcpy(out[0..at], items[0..at]);
    out[at] = item;
    @memcpy(out[at + 1 ..], items[at..]);
    return .{ .items = out, .index = at };
}

/// The menu without the item at `index` and its submenu
pub fn remove(arena: std.mem.Allocator, items: []const Item, index: usize) EditError!Edited {
    if (index >= items.len) return error.NothingThere;
    const end = menu.after(items, index);
    const out = try arena.alloc(Item, items.len - (end - index));
    @memcpy(out[0..index], items[0..index]);
    @memcpy(out[index..], items[end..]);
    const left: ?usize = if (out.len == 0) null else if (index < out.len) index else index - 1;
    return .{ .items = out, .index = left };
}

/// The item at `index` with `item` in its place, keeping its ID and depth
pub fn replace(arena: std.mem.Allocator, items: []const Item, index: usize, item: Item) EditError!Edited {
    if (index >= items.len) return error.NothingThere;
    const out = try arena.dupe(Item, items);
    out[index] = item;
    out[index].id = items[index].id;
    out[index].depth = items[index].depth;
    return .{ .items = out, .index = index };
}

/// The item at `index` and its submenu swapped with the item before it at
/// its level (`up`) or after it, and that one's submenu
pub fn move(arena: std.mem.Allocator, items: []const Item, index: usize, up: bool) EditError!Edited {
    if (index >= items.len) return error.NothingThere;
    const first, const second = if (up) .{ previousSibling(items, index) orelse return error.NoRoom, index } else .{ index, nextSibling(items, index) orelse return error.NoRoom };
    const end = menu.after(items, second);
    const out = try arena.alloc(Item, items.len);
    @memcpy(out[0..first], items[0..first]);
    const second_len = end - second;
    @memcpy(out[first..][0..second_len], items[second..end]);
    @memcpy(out[first + second_len .. end], items[first..second]);
    @memcpy(out[end..], items[end..]);
    return .{ .items = out, .index = if (up) first else first + second_len };
}

/// The item at `index` and its submenu, one level deeper: the last of the
/// submenu of the item before it at its level
pub fn indent(arena: std.mem.Allocator, items: []const Item, index: usize) EditError!Edited {
    if (index >= items.len) return error.NothingThere;
    const parent = previousSibling(items, index) orelse return error.NoRoom;
    if (items[parent].separator or menu.command(&items[parent])) return error.NoRoom;
    const end = menu.after(items, index);
    for (items[index..end]) |item| {
        if (item.depth == menu.max_depth) return error.NoRoom;
    }
    const out = try arena.dupe(Item, items);
    for (out[index..end]) |*item| item.depth += 1;
    return .{ .items = out, .index = index };
}

/// The item at `index` and its submenu, one level up: after the item whose
/// submenu it was
pub fn outdent(arena: std.mem.Allocator, items: []const Item, index: usize) EditError!Edited {
    if (index >= items.len) return error.NothingThere;
    if (items[index].depth == 0) return error.NoRoom;
    var parent = index;
    while (items[parent].depth >= items[index].depth) parent -= 1;
    const end = menu.after(items, index);
    const parent_end = menu.after(items, parent);
    const out = try arena.alloc(Item, items.len);
    // the item's later siblings stay in the parent's submenu, before it
    const len = end - index;
    @memcpy(out[0..index], items[0..index]);
    @memcpy(out[index..][0 .. parent_end - end], items[end..parent_end]);
    const at = index + (parent_end - end);
    @memcpy(out[at..][0..len], items[index..end]);
    @memcpy(out[parent_end..], items[parent_end..]);
    for (out[at..][0..len]) |*item| item.depth -= 1;
    return .{ .items = out, .index = at };
}

// the item before `index` at its level in the same submenu
fn previousSibling(items: []const Item, index: usize) ?usize {
    var k = index;
    while (k > 0) {
        k -= 1;
        if (items[k].depth < items[index].depth) return null;
        if (items[k].depth == items[index].depth) return k;
    }
    return null;
}

// the item after `index` and its submenu, at its level in the same submenu
fn nextSibling(items: []const Item, index: usize) ?usize {
    const k = menu.after(items, index);
    if (k < items.len and items[k].depth == items[index].depth) return k;
    return null;
}
