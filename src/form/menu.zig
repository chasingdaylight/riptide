//! A form's menu bar: its items depth first, each with its depth. An item
//! followed by deeper ones opens them as its submenu.

const std = @import("std");

pub const keys = @import("keys.zig");

pub const Item = struct {
    /// Which item it is through changes, as a control's ID; not in the file
    id: u32 = 0,
    /// 0 for the menu bar, 1 for a submenu of it, and so on
    depth: u8 = 0,
    text: []const u8 = "",
    /// The letter or digit Alt picks it by, which its text has; 0 for none
    letter: u8 = 0,
    /// The keys that click it from anywhere in the form; key `none` for none
    shortcut: keys.Shortcut = .{},
    /// A line between items, with nothing else
    separator: bool = false,
    /// The function that handles a click on it; empty for none
    click: []const u8 = "",
};

/// The most items a menu has, submenus' included
pub const max_items = 1024;
/// The deepest an item is
pub const max_depth = 7;

/// What is wrong with an item
pub const Fault = enum {
    /// more than one deeper than the item before it, or the first not at the menu bar
    too_deep,
    /// a separator with a text, a letter, a shortcut, a handler or items of its own
    separator_content,
    /// an item that opens a submenu and has a handler or a shortcut
    submenu_click,
    /// a shortcut with modifiers and no key
    bad_shortcut,
    /// the shortcut of an item before it
    duplicate_shortcut,
    /// a letter that is not an ASCII letter or digit, or that its text does not have
    bad_letter,
    bad_text,
    too_many,

    pub fn say(self: Fault, writer: *std.Io.Writer, index: usize) std.Io.Writer.Error!void {
        try writer.print("menu item {d} ", .{index + 1});
        try writer.writeAll(switch (self) {
            .too_deep => "is more than one level below the item before it",
            .separator_content => "is a separator with a text, a letter, a shortcut, a handler or items",
            .submenu_click => "opens a submenu and has a handler or a shortcut too",
            .bad_shortcut => "has a shortcut with no key",
            .duplicate_shortcut => "has the shortcut of an item before it",
            .bad_letter => "has a letter that is not a letter or digit of its text",
            .bad_text => "has a text that is not UTF-8",
            .too_many => "is one too many",
        });
    }
};

pub const Problem = struct { index: usize, fault: Fault };

/// Whether the item at `index` opens a submenu: the next item is deeper
pub fn opens(items: []const Item, index: usize) bool {
    return index + 1 < items.len and items[index + 1].depth > items[index].depth;
}

/// Whether the item is a command, with a handler or a shortcut, which opens no submenu
pub fn command(item: *const Item) bool {
    return item.click.len != 0 or item.shortcut.key != .none;
}

/// The first thing wrong with the menu, but for its handlers' names, or null
pub fn problem(items: []const Item) ?Problem {
    for (items, 0..) |*item, i| {
        if (i == max_items) return .{ .index = i, .fault = .too_many };
        const before: u8 = if (i == 0) 0 else items[i - 1].depth + 1;
        if (item.depth > before or item.depth > max_depth) return .{ .index = i, .fault = .too_deep };
        if (!std.unicode.utf8ValidateSlice(item.text)) return .{ .index = i, .fault = .bad_text };
        if (item.separator) {
            if (item.text.len != 0 or item.letter != 0 or item.click.len != 0 or opens(items, i) or !item.shortcut.eql(.{})) return .{ .index = i, .fault = .separator_content };
            continue;
        }
        if (opens(items, i) and command(item)) return .{ .index = i, .fault = .submenu_click };
        if (item.shortcut.key == .none and !item.shortcut.eql(.{})) return .{ .index = i, .fault = .bad_shortcut };
        if (item.shortcut.key != .none) {
            for (items[0..i]) |earlier| {
                if (earlier.shortcut.eql(item.shortcut)) return .{ .index = i, .fault = .duplicate_shortcut };
            }
        }
        if (item.letter != 0 and !hasLetter(item.text, item.letter)) return .{ .index = i, .fault = .bad_letter };
    }
    return null;
}

/// Whether `letter` is an ASCII letter or digit that `text` has, in either
/// case, before any tab
pub fn hasLetter(text: []const u8, letter: u8) bool {
    if (!std.ascii.isAlphanumeric(letter)) return false;
    const end = std.mem.findScalar(u8, text, '\t') orelse text.len;
    for (text[0..end]) |c| {
        if (std.ascii.toLower(c) == std.ascii.toLower(letter)) return true;
    }
    return false;
}

/// Whether two menus say the same, whatever their items' IDs
pub fn same(a: []const Item, b: []const Item) bool {
    if (a.len != b.len) return false;
    for (a, b) |x, y| {
        if (x.depth != y.depth or x.letter != y.letter or x.separator != y.separator or !x.shortcut.eql(y.shortcut)) return false;
        if (!std.mem.eql(u8, x.text, y.text) or !std.mem.eql(u8, x.click, y.click)) return false;
    }
    return true;
}

/// The index after the item at `index` and its submenu
pub fn after(items: []const Item, index: usize) usize {
    var k = index + 1;
    while (k < items.len and items[k].depth > items[index].depth) k += 1;
    return k;
}

/// The index of the item whose submenu the item at `index` is in; null on the menu bar
pub fn parent(items: []const Item, index: usize) ?usize {
    var k = index;
    while (k > 0) {
        k -= 1;
        if (items[k].depth < items[index].depth) return k;
    }
    return null;
}

/// The items of the submenu of the item at `index`, or of the menu bar for
/// null: an iterator of their indices
pub fn children(items: []const Item, index: ?usize) Children {
    const start = if (index) |i| i + 1 else 0;
    const depth: u8 = if (index) |i| items[i].depth + 1 else 0;
    return .{ .items = items, .at = start, .depth = depth };
}

pub const Children = struct {
    items: []const Item,
    at: usize,
    depth: u8,

    pub fn next(self: *Children) ?usize {
        if (self.at >= self.items.len or self.items[self.at].depth != self.depth) return null;
        const i = self.at;
        self.at = after(self.items, i);
        return i;
    }

    /// How many are left
    pub fn count(self: Children) usize {
        var copy = self;
        var n: usize = 0;
        while (copy.next() != null) n += 1;
        return n;
    }
};
