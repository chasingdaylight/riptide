//! Writing a form's menu whole, as the value of the description's `.menu`:
//! an item a line, a submenu's items on lines of their own below it.

const std = @import("std");

const literal = @import("literal.zig");
const menu = @import("../form/menu.zig");
const read_menu = @import("read_menu.zig");
const syntax = @import("syntax.zig");

const Writer = std.Io.Writer;

/// What a level of the menu is indented by, more than the one above
const unit = "    ";

/// The value of `.menu` for `items`, its lines after the first indented by
/// `indent`, the indent of the description's fields
pub fn value(arena: std.mem.Allocator, language: syntax.Language, items: []const menu.Item, indent: []const u8) error{OutOfMemory}![]const u8 {
    var out: Writer.Allocating = .init(arena);
    _ = level(&out.writer, language, items, 0, indent) catch return error.OutOfMemory;
    return out.written();
}

/// The number of items on the menu bar, C's `.menu_count`
pub fn topCount(items: []const menu.Item) usize {
    var n: usize = 0;
    for (items) |item| n += @intFromBool(item.depth == 0);
    return n;
}

// writes the list of the items from `start` at its depth; returns the index after them
fn level(w: *Writer, language: syntax.Language, items: []const menu.Item, start: usize, indent: []const u8) Writer.Error!usize {
    const depth = items[start].depth;
    try w.writeAll(switch (language) {
        .zig => "&.{\n",
        .c => "(const " ++ read_menu.item_type ++ "[]){\n",
    });
    var i = start;
    while (i < items.len and items[i].depth == depth) {
        const item = &items[i];
        try indentBy(w, indent, depth + 1);
        try w.writeAll(if (language == .zig) ".{ " else "{ ");
        if (item.separator) {
            try w.writeAll(".separator = true");
        } else {
            try w.writeAll(".text = ");
            try literal.string(w, language, item.text);
        }
        if (item.letter != 0) {
            try w.writeAll(", .letter = ");
            try literal.letter(w, item.letter);
        }
        if (item.shortcut.key != .none) {
            try w.writeAll(if (language == .zig) ", .shortcut = .{ .key = " else ", .shortcut = { .key = ");
            try literal.key(w, language, item.shortcut.key);
            if (item.shortcut.ctrl) try w.writeAll(", .ctrl = true");
            if (item.shortcut.shift) try w.writeAll(", .shift = true");
            if (item.shortcut.alt) try w.writeAll(", .alt = true");
            try w.writeAll(" }");
        }
        if (item.click.len != 0) {
            try w.writeAll(", .click = ");
            try literal.handler(w, language, item.click);
        }
        if (menu.opens(items, i)) {
            try w.writeAll(", .items = ");
            const end = try level(w, language, items, i + 1, indent);
            if (language == .c) try w.print(", .count = {d}", .{siblings(items, i + 1)});
            i = end;
        } else i += 1;
        try w.writeAll(" },\n");
    }
    try indentBy(w, indent, depth);
    try w.writeByte('}');
    return i;
}

fn indentBy(w: *Writer, indent: []const u8, levels: usize) Writer.Error!void {
    try w.writeAll(indent);
    for (0..levels) |_| try w.writeAll(unit);
}

// the number of items at the depth of `start` from it, to the end of their submenu
fn siblings(items: []const menu.Item, start: usize) usize {
    var n: usize = 0;
    var i = start;
    while (i < items.len and items[i].depth == items[start].depth) : (i = menu.after(items, i)) n += 1;
    return n;
}
