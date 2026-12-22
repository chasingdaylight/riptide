//! The menu editor of the properties, shown with the form's own: a row an
//! item, the selected item's text, letter, shortcut and handler, and the buttons that
//! add, remove and move items. Each change is one step of the history; what
//! keeps one from being made is said in words.

const std = @import("std");

const Form = @import("../form/Form.zig");
const Session = @import("Session.zig");
const menu_editing = @import("menu_editing.zig");

const Allocator = std.mem.Allocator;
const Item = Form.menus.Item;
const keys = Form.menus.keys;

pub const Field = enum { text, letter, shortcut, click };
/// In `Field`'s order
pub const labels = [_][]const u8{ "Item text", "Letter", "Shortcut", "Click" };

/// What a button of the editor does to the menu
pub const Op = enum { item, separator, sub_item, remove, up, down, indent, outdent };
/// In `Op`'s order
pub const op_labels = [_][]const u8{ "Add", "Line", "Sub item", "Remove", "Up", "Down", "In", "Out" };

comptime {
    std.debug.assert(labels.len == @typeInfo(Field).@"enum".field_names.len);
    std.debug.assert(op_labels.len == @typeInfo(Op).@"enum".field_names.len);
}

/// What a button did: the item to select, and why nothing changed, if it did not
pub const Outcome = struct { index: ?usize, why: ?[]const u8 = null };

/// A row's text: the item's, indented by its depth, a separator as a line
pub fn rowText(arena: Allocator, item: *const Item) Allocator.Error![]const u8 {
    const indent = try arena.alloc(u8, @as(usize, item.depth) * 4);
    @memset(indent, ' ');
    if (item.separator) return arena.print("{s}----", .{indent});
    const words = if (item.text.len == 0) "(no text)" else item.text;
    var out: std.Io.Writer.Allocating = .init(arena);
    rowLine(&out.writer, indent, words, item) catch return error.OutOfMemory;
    return out.written();
}

// the text, its letter in parentheses and its shortcut after a gap
fn rowLine(w: *std.Io.Writer, indent: []const u8, words: []const u8, item: *const Item) std.Io.Writer.Error!void {
    try w.print("{s}{s}", .{ indent, words });
    if (item.letter != 0) try w.print(" ({c})", .{item.letter});
    if (item.shortcut.key == .none) return;
    try w.writeAll("    ");
    try keys.format(w, item.shortcut);
}

/// Whether the selected item's `field` is shown: a separator has none, and
/// an item that opens a submenu has no handler or shortcut
pub fn shown(session: *const Session, index: ?usize, field: Field) bool {
    const i = index orelse return false;
    const items = session.form.menu;
    if (i >= items.len or items[i].separator) return false;
    return (field != .click and field != .shortcut) or !Form.menus.opens(items, i);
}

pub fn value(arena: Allocator, session: *const Session, index: usize, field: Field) Allocator.Error![]const u8 {
    const items = session.form.menu;
    if (index >= items.len) return "";
    const item = &items[index];
    return switch (field) {
        .text => item.text,
        .letter => if (item.letter == 0) "" else arena.print("{c}", .{item.letter}),
        .shortcut => shortcut: {
            var out: std.Io.Writer.Allocating = .init(arena);
            keys.format(&out.writer, item.shortcut) catch return error.OutOfMemory;
            break :shortcut out.written();
        },
        .click => item.click,
    };
}

/// Sets the item's `field` to what `text` says, as one step. Returns null, or
/// why it was not taken, in `arena`. A text without the item's letter drops it.
pub fn set(arena: Allocator, session: *Session, index: usize, field: Field, text: []const u8) Allocator.Error!?[]const u8 {
    const items = session.form.menu;
    if (index >= items.len) return null;
    const keep = session.arena.allocator();
    var item = items[index];
    const trimmed = std.mem.trim(u8, text, " \t");
    switch (field) {
        .text => {
            if (!std.unicode.utf8ValidateSlice(text)) return "The text is not valid UTF-8.";
            item.text = try keep.dupe(u8, text);
            if (item.letter != 0 and !Form.menus.hasLetter(item.text, item.letter)) item.letter = 0;
        },
        .letter => {
            if (trimmed.len == 0) {
                item.letter = 0;
            } else if (trimmed.len != 1 or !Form.menus.hasLetter(item.text, trimmed[0])) {
                return try arena.print("The letter is one letter or digit of the item's text, not \"{s}\".", .{trimmed});
            } else item.letter = trimmed[0];
        },
        .shortcut => {
            const shortcut = keys.parse(trimmed) catch return try arena.print("\"{s}\" is no shortcut: a shortcut is a key after any of Ctrl+, Shift+ and Alt+, as Ctrl+O, F5 or Ctrl+Shift+Del.", .{trimmed});
            if (shortcut.key != .none) {
                for (items, 0..) |other, k| {
                    if (k != index and other.shortcut.eql(shortcut)) return try arena.print("Another menu item has the shortcut {s}.", .{trimmed});
                }
            }
            item.shortcut = shortcut;
        },
        .click => {
            if (trimmed.len != 0 and !Form.isName(trimmed)) return try arena.print("\"{s}\" cannot name a function: a name is letters, digits and underscores, does not begin with a digit, and is no keyword of C or Zig.", .{trimmed});
            if (trimmed.len != 0) {
                if (session.cClashOf(trimmed, .function)) |with| {
                    var out: std.Io.Writer.Allocating = .init(arena);
                    with.say(&out.writer, trimmed) catch return error.OutOfMemory;
                    return out.written();
                }
                if (session.mismatched(trimmed, .plain)) return try arena.print(Session.mismatch_message, .{trimmed});
            }
            item.click = try keep.dupe(u8, trimmed);
        },
    }
    const edited = menu_editing.replace(keep, items, index, item) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.NothingThere, error.NoRoom => null,
    };
    try session.setMenu(edited.items);
    return null;
}

/// Does what the button `op` does to the menu, the item at `selected` being
/// the one selected, as one step
pub fn apply(session: *Session, selected: ?usize, op: Op) Allocator.Error!Outcome {
    const keep = session.arena.allocator();
    const items = session.form.menu;
    const id = session.next_id;
    const edited = switch (op) {
        .item => menu_editing.add(keep, items, selected, .item, id),
        .separator => menu_editing.add(keep, items, selected, .separator, id),
        .sub_item => menu_editing.add(keep, items, selected, .sub_item, id),
        .remove => menu_editing.remove(keep, items, selected orelse return .{ .index = null }),
        .up => menu_editing.move(keep, items, selected orelse return .{ .index = null }, true),
        .down => menu_editing.move(keep, items, selected orelse return .{ .index = null }, false),
        .indent => menu_editing.indent(keep, items, selected orelse return .{ .index = null }),
        .outdent => menu_editing.outdent(keep, items, selected orelse return .{ .index = null }),
    } catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.NothingThere => .{ .index = selected, .why = "Select a menu item first." },
        error.NoRoom => .{ .index = selected, .why = why(op) },
    };
    if (edited.items.len > items.len) session.next_id += 1;
    try session.setMenu(edited.items);
    return .{ .index = edited.index };
}

fn why(op: Op) []const u8 {
    return switch (op) {
        .item, .separator => "The menu has as many items as it can.",
        .sub_item => "A line, an item with a handler or a shortcut, or one as deep as a menu goes, opens no submenu.",
        .remove => "Select a menu item first.",
        .up => "The item is the first of its menu.",
        .down => "The item is the last of its menu.",
        .indent => "The item before it at its level is a line or has a handler or a shortcut, or there is none, or the menu is as deep as it goes.",
        .outdent => "The item is on the menu bar already.",
    };
}
