//! Writing a form's menu, as the value of the description's `.menu`: whole
//! for a form that had none, an item a line, a submenu's items on lines of
//! their own below it; otherwise item by item, as the rows are (`list.zig`),
//! so that each item keeps its text and its comments. Items are matched by
//! their IDs; one moved to another submenu takes the comments above it and on
//! its line along when both submenus are written an item a line.

const std = @import("std");

const Layout = @import("Layout.zig");
const edit = @import("edit.zig");
const lists = @import("list.zig");
const literal = @import("literal.zig");
const menu = @import("../form/menu.zig");
const read_menu = @import("read_menu.zig");
const syntax = @import("syntax.zig");
const write_field = @import("write_field.zig");

const Edit = edit.Edit;
const Item = menu.Item;
const Writer = std.Io.Writer;

pub const Error = lists.Error;

/// The value of `.menu` for `items`, its lines after the first indented by
/// `indent`, the indent of the description's fields
pub fn value(arena: std.mem.Allocator, language: syntax.Language, items: []const Item, indent: []const u8) Error![]const u8 {
    var r: Rewriting = try .init(arena, language, "", null, &.{}, &.{}, items);
    return r.freshList(null, indent);
}

/// The edits that make a menu as read say another
pub const Rewriting = struct {
    arena: std.mem.Allocator,
    language: syntax.Language,
    text: []const u8,
    layout: []const Layout.MenuItem,
    old: []const Item,
    new: []const Item,
    /// The old item each new one is, by its ID
    match: []const ?usize,
    /// Each old item's span, the list it is in, and where in it
    spans: []Layout.Span,
    homes: []Layout.List,
    positions: []usize,

    /// `old` is the menu `text` holds, its bar's list `bar` and its items `layout`
    pub fn init(arena: std.mem.Allocator, language: syntax.Language, text: []const u8, bar: ?Layout.List, layout: []const Layout.MenuItem, old: []const Item, new: []const Item) error{OutOfMemory}!Rewriting {
        const match = try arena.alloc(?usize, new.len);
        const taken = try arena.alloc(bool, old.len);
        @memset(taken, false);
        for (new, match) |wanted, *m| {
            m.* = for (old, 0..) |o, i| {
                if (!taken[i] and o.id == wanted.id) {
                    taken[i] = true;
                    break i;
                }
            } else null;
        }
        var self: Rewriting = .{
            .arena = arena,
            .language = language,
            .text = text,
            .layout = layout,
            .old = old,
            .new = new,
            .match = match,
            .spans = try arena.alloc(Layout.Span, old.len),
            .homes = try arena.alloc(Layout.List, old.len),
            .positions = try arena.alloc(usize, old.len),
        };
        if (bar) |l| self.place(l, null);
        for (layout, 0..) |where, p| {
            if (where.items) |l| self.place(l, p);
        }
        return self;
    }

    fn place(self: *Rewriting, l: Layout.List, parent: ?usize) void {
        var it = menu.children(self.old, parent);
        var k: usize = 0;
        while (it.next()) |o| : (k += 1) {
            if (k >= l.items.len) return;
            self.spans[o] = l.items[k];
            self.homes[o] = l;
            self.positions[o] = k;
        }
    }

    /// Adds to `out` the edits that make `l`, the submenu of the old item
    /// `old_parent` (the bar for null), hold the submenu of the new item
    /// `new_parent`, which is it: those within its items when they are the
    /// same, else one that lists them again
    pub fn list(self: *Rewriting, l: Layout.List, old_parent: ?usize, new_parent: ?usize, out: *std.ArrayList(Edit)) Error!void {
        const by_lines = try lists.byLines(self.arena, self.text, l);
        const indent = try lists.itemIndent(self.arena, self.text, l);
        var order: std.ArrayList(lists.Item) = .empty;
        var inner: std.ArrayList(Edit) = .empty;
        var same = true;
        var it = menu.children(self.new, new_parent);
        while (it.next()) |n| {
            const o = self.match[n] orelse {
                try order.append(self.arena, .{ .new = try self.fresh(n, indent) });
                same = false;
                continue;
            };
            if (menu.parent(self.old, o) == old_parent) {
                same = same and self.positions[o] == order.items.len;
                try order.append(self.arena, .{ .old = self.positions[o] });
                try self.edits(o, n, &inner);
            } else {
                try order.append(self.arena, try self.moved(o, n, indent, by_lines));
                same = false;
            }
        }
        if (same and order.items.len == l.items.len) return out.appendSlice(self.arena, inner.items);
        edit.sort(inner.items);
        try out.append(self.arena, try lists.relist(self.arena, self.text, l, order.items, inner.items));
    }

    /// Adds to `out` the edits within the old item `o` that make it say the new item `n`
    fn edits(self: *Rewriting, o: usize, n: usize, out: *std.ArrayList(Edit)) Error!void {
        const was = &self.old[o];
        const now = &self.new[n];
        const where = &self.layout[o];
        const own = &where.init;
        if (!std.mem.eql(u8, was.text, now.text)) try self.set(out, own, .text, if (now.text.len == 0) null else try self.literalOf(.text, now));
        if (was.letter != now.letter) try self.set(out, own, .letter, if (now.letter == 0) null else try self.literalOf(.letter, now));
        if (!was.shortcut.eql(now.shortcut)) try self.shortcut(out, where, was, now);
        if (was.separator != now.separator) try self.set(out, own, .separator, if (now.separator) "true" else null);
        if (!std.mem.eql(u8, was.click, now.click)) try self.set(out, own, .click, if (now.click.len == 0) null else try self.literalOf(.click, now));
        const count = menu.children(self.new, n).count();
        const c = self.language == .c;
        if (where.items) |l| {
            if (count == 0) {
                try self.set(out, own, .items, null);
                if (c) try self.set(out, own, .count, null);
                return;
            }
            try self.list(l, o, n, out);
            if (c and count != menu.children(self.old, o).count()) try self.set(out, own, .count, try self.arena.print("{d}", .{count}));
        } else if (count != 0) {
            try self.set(out, own, .items, try self.freshList(n, lists.indentAt(self.text, self.spans[o].start)));
            if (c) try self.set(out, own, .count, try self.arena.print("{d}", .{count}));
        }
    }

    /// The shortcut's edits: its fields one by one when it had one, else whole
    fn shortcut(self: *Rewriting, out: *std.ArrayList(Edit), where: *const Layout.MenuItem, item_was: *const Item, item_now: *const Item) Error!void {
        const was = item_was.shortcut;
        const now = item_now.shortcut;
        if (now.key == .none) return self.set(out, &where.init, .shortcut, null);
        const keys_of = where.shortcut orelse return self.set(out, &where.init, .shortcut, try self.literalOf(.shortcut, item_now));
        if (was.key == .none) return self.set(out, &where.init, .shortcut, try self.literalOf(.shortcut, item_now));
        if (was.key != now.key) try self.set(out, &keys_of, .key, try self.literalOf(.key, item_now));
        if (was.ctrl != now.ctrl) try self.set(out, &keys_of, .ctrl, if (now.ctrl) "true" else null);
        if (was.shift != now.shift) try self.set(out, &keys_of, .shift, if (now.shift) "true" else null);
        if (was.alt != now.alt) try self.set(out, &keys_of, .alt, if (now.alt) "true" else null);
    }

    /// The text of the old item `o` saying the new item `n`, for a list
    /// whose new items' lines are indented by `indent`
    fn moved(self: *Rewriting, o: usize, n: usize, indent: []const u8, by_lines: bool) Error!lists.Item {
        var local: std.ArrayList(Edit) = .empty;
        try self.edits(o, n, &local);
        const span = self.spans[o];
        const from = lists.indentAt(self.text, span.start);
        const chunk = try lists.lineSpan(self.arena, self.text, self.homes[o], self.positions[o]);
        if (chunk) |lines| {
            if (by_lines) {
                if (!lists.commaAfter(self.text, span.end)) try local.append(self.arena, .{ .start = span.end, .end = span.end, .text = "," });
                edit.sort(local.items);
                return .{ .lines = try lists.reindent(self.arena, try self.render(lines, local.items), from, indent, true) };
            }
            // its comments would be left behind
            if (lists.hasComment(self.text[lines.start..span.start]) or lists.hasComment(self.text[span.end..lines.end])) return error.CommentInTheWay;
        }
        edit.sort(local.items);
        return .{ .new = try lists.reindent(self.arena, try self.render(span, local.items), from, indent, false) };
    }

    /// A new item, its first line indented by `indent`
    fn fresh(self: *Rewriting, n: usize, indent: []const u8) Error![]const u8 {
        var out: Writer.Allocating = .init(self.arena);
        const w = &out.writer;
        fields(w, self.language, &self.new[n]) catch return error.OutOfMemory;
        const count = menu.children(self.new, n).count();
        if (count != 0) {
            const sub = try self.freshList(n, indent);
            w.print(", .items = {s}", .{sub}) catch return error.OutOfMemory;
            if (self.language == .c) w.print(", .count = {d}", .{count}) catch return error.OutOfMemory;
        }
        w.writeAll(" }") catch return error.OutOfMemory;
        return out.written();
    }

    /// The submenu of the new item `parent` (the bar for null) written whole,
    /// an item a line, on a line indented by `indent`
    pub fn freshList(self: *Rewriting, parent: ?usize, indent: []const u8) Error![]const u8 {
        const deeper = try std.mem.concat(self.arena, u8, &.{ indent, lists.indent_unit });
        var out: Writer.Allocating = .init(self.arena);
        const w = &out.writer;
        w.writeAll(switch (self.language) {
            .zig => "&.{\n",
            .c => "(const " ++ read_menu.item_type ++ "[]){\n",
        }) catch return error.OutOfMemory;
        var it = menu.children(self.new, parent);
        while (it.next()) |n| {
            const line: lists.Item = if (self.match[n]) |o| try self.moved(o, n, deeper, true) else .{ .new = try self.fresh(n, deeper) };
            (switch (line) {
                .lines => |t| w.writeAll(t),
                .new => |t| w.print("{s}{s},\n", .{ deeper, t }),
                .old => unreachable,
            }) catch return error.OutOfMemory;
        }
        w.print("{s}}}", .{indent}) catch return error.OutOfMemory;
        return out.written();
    }

    fn set(self: *Rewriting, out: *std.ArrayList(Edit), of: *const Layout.Init, field: Layout.Field, to: ?[]const u8) error{OutOfMemory}!void {
        return write_field.set(self.arena, self.text, out, of, field, to);
    }

    fn render(self: *Rewriting, span: Layout.Span, within: []const Edit) error{OutOfMemory}![]const u8 {
        var out: Writer.Allocating = .init(self.arena);
        edit.render(&out.writer, self.text, span.start, span.end, within) catch return error.OutOfMemory;
        return out.written();
    }

    /// A field's value as the language writes it; panics on a field items do not have
    fn literalOf(self: *Rewriting, field: Layout.Field, it: *const Item) error{OutOfMemory}![]const u8 {
        var out: Writer.Allocating = .init(self.arena);
        const w = &out.writer;
        (switch (field) {
            .text => literal.string(w, self.language, it.text),
            .letter => literal.letter(w, it.letter),
            .click => literal.handler(w, self.language, it.click),
            .shortcut => writeShortcut(w, self.language, it.shortcut),
            .key => literal.key(w, self.language, it.shortcut.key),
            else => unreachable,
        }) catch return error.OutOfMemory;
        return out.written();
    }
};

/// An item's struct literal up to its submenu: its opening brace and its fields
fn fields(w: *Writer, language: syntax.Language, item: *const Item) Writer.Error!void {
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
        try w.writeAll(", .shortcut = ");
        try writeShortcut(w, language, item.shortcut);
    }
    if (item.click.len != 0) {
        try w.writeAll(", .click = ");
        try literal.handler(w, language, item.click);
    }
}

fn writeShortcut(w: *Writer, language: syntax.Language, s: menu.keys.Shortcut) Writer.Error!void {
    try w.writeAll(if (language == .zig) ".{ .key = " else "{ .key = ");
    try literal.key(w, language, s.key);
    if (s.ctrl) try w.writeAll(", .ctrl = true");
    if (s.shift) try w.writeAll(", .shift = true");
    if (s.alt) try w.writeAll(", .alt = true");
    try w.writeAll(" }");
}
