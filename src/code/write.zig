//! Writing a form back into its file by editing the text where the form
//! changed: a changed value replaces that value alone, a new control adds
//! a row and a name, a removed one takes its row and name out, a reorder
//! moves them (see `list.zig`), and everything else stays byte for byte.

const std = @import("std");

const Form = @import("../form/Form.zig");
const kinds = @import("../form/kinds.zig");
const Layout = @import("Layout.zig");
const Source = @import("Source.zig");
const edit = @import("edit.zig");
const list = @import("list.zig");
const literal = @import("literal.zig");
const menus = @import("../form/menu.zig");
const read = @import("read.zig");
const read_c = @import("read_c.zig");
const read_zig = @import("read_zig.zig");
const write_menu = @import("write_menu.zig");

const Edit = edit.Edit;
const Field = Layout.Field;
const Writer = std.Io.Writer;

/// `CommentInMenu`: the menu changed and its value holds a comment, which
/// writing it again would lose
pub const Error = list.Error || error{CommentInMenu};

/// The texts of `source`'s files (in `Layout.Part`'s order) edited to hold
/// `form`, whose controls are matched with the rows by their IDs. `form`
/// has no `Form.problem`. Everything is allocated in `arena`.
pub fn write(arena: std.mem.Allocator, source: *const Source, form: *const Form) Error![2][]const u8 {
    var w: Writing = .{ .arena = arena, .source = source };
    const old = source.form.controls;
    const new = form.controls;
    const old_of_new = try arena.alloc(?usize, new.len);
    var kept: usize = 0;
    var in_order = true;
    var last: ?usize = null;
    for (new, old_of_new) |*c, *match| {
        match.* = for (old, 0..) |*o, i| {
            if (o.id == c.id) break i;
        } else null;
        if (match.*) |i| {
            kept += 1;
            if (last) |l| in_order = in_order and i > l;
            last = i;
        }
    }

    for (new, old_of_new) |*c, match| {
        if (match) |i| try w.row(i, &old[i], c);
    }
    if (kept != old.len or kept != new.len or !in_order) try w.reorder(new, old_of_new);
    try w.description(&source.form, form);
    if (source.language == .c) try w.prototypes(&source.form, form);

    var texts: [2][]const u8 = source.texts;
    for (&texts, &w.edits, source.texts) |*out, *edits, text| {
        if (edits.items.len != 0) out.* = try edit.apply(arena, text, edits.items);
    }
    return texts;
}

const Writing = struct {
    arena: std.mem.Allocator,
    source: *const Source,
    edits: [2]std.ArrayList(Edit) = .{ .empty, .empty },

    fn add(self: *Writing, part: Layout.Part, e: Edit) error{OutOfMemory}!void {
        try self.edits[@backingInt(part)].append(self.arena, e);
    }

    fn has(self: *const Writing, part: Layout.Part, e: Edit) bool {
        for (self.edits[@backingInt(part)].items) |o| {
            if (o.start == e.start and o.end == e.end and std.mem.eql(u8, o.text, e.text)) return true;
        }
        return false;
    }

    fn text(self: *const Writing, part: Layout.Part) []const u8 {
        return self.source.texts[@backingInt(part)];
    }

    fn print(self: *Writing, comptime fmt: []const u8, args: anytype) error{OutOfMemory}![]const u8 {
        return self.arena.print(fmt, args);
    }

    /// The edits that make the row at `index`, which says `old`, say `new`
    fn row(self: *Writing, index: usize, old: *const Form.Control, new: *const Form.Control) error{OutOfMemory}!void {
        const layout = &self.source.layout;
        if (!std.mem.eql(u8, old.name, new.name)) {
            try self.add(layout.names.part, .{ .start = layout.names.items[index].start, .end = layout.names.items[index].end, .text = new.name });
            if (layout.designators.len != 0) {
                const d = layout.designators[index];
                try self.add(layout.rows.part, .{ .start = d.start, .end = d.end, .text = new.name });
            }
        }
        const init = &layout.row_inits[index];
        if (old.kind != new.kind) try self.set(init, .kind, try self.value(.kind, new));
        if (!std.mem.eql(u8, old.text, new.text)) try self.set(init, .text, try self.value(.text, new));
        if (old.x != new.x) try self.set(init, .x, try self.value(.x, new));
        if (old.y != new.y) try self.set(init, .y, try self.value(.y, new));
        if (old.width != new.width) try self.set(init, .width, try self.value(.width, new));
        if (old.height != new.height) try self.set(init, .height, try self.value(.height, new));
        for (std.enums.values(kinds.Flag)) |flag| {
            const on = new.flags.contains(flag);
            if (old.flags.contains(flag) != on) try self.set(init, flagField(flag), if (on) try self.value(flagField(flag), new) else null);
        }
        if (old.alignment != new.alignment) try self.set(init, .alignment, if (new.alignment == .left) null else try self.value(.alignment, new));
        if (!std.meta.eql(old.anchor, new.anchor)) try self.set(init, .anchor, if (new.anchor.isDefault()) null else try self.value(.anchor, new));
        if (old.dock != new.dock) try self.set(init, .dock, if (new.dock == .none) null else try self.value(.dock, new));
        if (!Form.samePages(old.pages, new.pages)) {
            const none = new.pages.len == 0;
            try self.set(init, .pages, if (none) null else try self.value(.pages, new));
            if (self.source.language == .c) try self.set(init, .page_count, if (none) null else try self.value(.page_count, new));
        }
        if (!std.mem.eql(u8, old.tab, new.tab)) try self.set(init, .tab, if (new.tab.len == 0) null else try self.value(.tab, new));
        if (old.page != new.page) try self.set(init, .page, if (new.page == 0) null else try self.value(.page, new));
        if (old.minimum != new.minimum) try self.set(init, .minimum, if (new.minimum == 0) null else try self.value(.minimum, new));
        if (old.maximum != new.maximum or old.minimum != new.minimum) try self.set(init, .maximum, if (self.omitsMaximum(new)) null else try self.value(.maximum, new));
        if (old.value != new.value) try self.set(init, .value, if (new.value == 0) null else try self.value(.value, new));
        for (std.enums.values(kinds.Event)) |event| {
            const now = new.handlers.get(event);
            if (std.mem.eql(u8, old.handlers.get(event), now)) continue;
            try self.set(init, eventField(event), if (now.len == 0) null else try self.value(eventField(event), new));
        }
    }

    /// A row's field's value as the language writes it
    fn value(self: *Writing, field: Field, c: *const Form.Control) error{OutOfMemory}![]const u8 {
        var out: Writer.Allocating = .init(self.arena);
        const w = &out.writer;
        const language = self.source.language;
        (switch (field) {
            .kind => literal.kind(w, language, c.kind),
            .text => literal.string(w, language, c.text),
            .x => w.print("{d}", .{c.x}),
            .y => w.print("{d}", .{c.y}),
            .width => w.print("{d}", .{c.width}),
            .height => w.print("{d}", .{c.height}),
            .disabled, .hidden, .read_only, .password, .multiline, .default_button, .sorted => literal.boolean(w, true),
            .alignment => literal.tag(w, language, c.alignment),
            .anchor => literal.anchor(w, language, c.anchor),
            .dock => literal.dock(w, language, c.dock),
            .pages => literal.pages(w, language, c.pages),
            .page_count => w.print("{d}", .{c.pages.len}),
            .tab => literal.tab(w, language, c.tab),
            .page => w.print("{d}", .{c.page}),
            .minimum => w.print("{d}", .{c.minimum}),
            .maximum => w.print("{d}", .{c.maximum}),
            .value => w.print("{d}", .{c.value}),
            inline .click, .change, .select, .double_click, .got_focus, .lost_focus, .key_down, .character => |f| literal.handler(w, language, c.handlers.get(@field(kinds.Event, @tagName(f)))),
            .left, .top, .right, .bottom, .none, .title, .letter, .shortcut, .key, .ctrl, .shift, .alt, .separator, .items, .min_width, .min_height, .load, .resize, .closing, .menu, .menu_count, .controls, .count, .tab_order, .tab_count => unreachable,
        }) catch return error.OutOfMemory;
        return out.written();
    }

    /// Gives `field` of the struct literal `init` the value `to`, or takes it out when `to` is null
    fn set(self: *Writing, init: *const Layout.Init, field: Field, to: ?[]const u8) error{OutOfMemory}!void {
        const t = self.text(init.part);
        const lines = isMultiline(t, init);
        for (init.entries, 0..) |*entry, at| {
            if (entry.field != field) continue;
            if (to) |v| return self.add(init.part, .{ .start = entry.value.start, .end = entry.value.end, .text = v });
            // take the field out
            if (lines) return self.add(init.part, .{ .start = read.lineStart(t, entry.whole.start), .end = read.lineEnd(t, entry.whole.end), .text = "" });
            if (at > 0) return self.add(init.part, .{ .start = init.entries[at - 1].value.end, .end = entry.value.end, .text = "" });
            const end = if (init.entries.len > 1) init.entries[1].whole.start else entry.whole.end;
            return self.add(init.part, .{ .start = entry.whole.start, .end = end, .text = "" });
        }
        const v = to orelse return;
        // after the last field that comes before it, or before the first
        var after: ?*const Layout.Entry = null;
        var after_rank: usize = 0;
        for (init.entries) |*entry| {
            const rank = @backingInt(entry.field);
            if (rank < @backingInt(field) and (after == null or rank > after_rank)) {
                after = entry;
                after_rank = rank;
            }
        }
        if (lines) {
            if (after) |a| {
                const comma: Edit = .{ .start = a.value.end, .end = a.value.end, .text = "," };
                if (!list.commaAfter(t, a.value.end) and !self.has(init.part, comma)) try self.add(init.part, comma);
                const at = read.lineEnd(t, a.whole.end);
                return self.add(init.part, .{ .start = at, .end = at, .text = try self.print("{s}.{t} = {s},\n", .{ list.indentAt(t, a.whole.start), field, v }) });
            }
            const first = init.entries[0].whole.start;
            const at = read.lineStart(t, first);
            return self.add(init.part, .{ .start = at, .end = at, .text = try self.print("{s}.{t} = {s},\n", .{ list.indentAt(t, first), field, v }) });
        }
        if (after) |a| return self.add(init.part, .{ .start = a.value.end, .end = a.value.end, .text = try self.print(", .{t} = {s}", .{ field, v }) });
        if (init.entries.len == 0) return self.add(init.part, .{ .start = init.open, .end = init.open, .text = try self.print(" .{t} = {s} ", .{ field, v }) });
        const first = init.entries[0].whole.start;
        return self.add(init.part, .{ .start = first, .end = first, .text = try self.print(".{t} = {s}, ", .{ field, v }) });
    }

    /// Rewrites the names and the rows in the new order
    fn reorder(self: *Writing, new: []const Form.Control, old_of_new: []const ?usize) Error!void {
        const layout = &self.source.layout;
        const c = self.source.language == .c;
        // C's enumeration ends with the count, which stays last
        const names = try self.arena.alloc(list.Item, new.len + @intFromBool(c));
        const rows = try self.arena.alloc(list.Item, new.len);
        for (new, old_of_new, names[0..new.len], rows) |*control, match, *name, *r| {
            if (match) |i| {
                name.* = .{ .old = i };
                r.* = .{ .old = i };
            } else {
                name.* = .{ .new = control.name };
                r.* = .{ .new = try self.newRow(control) };
            }
        }
        if (c) names[new.len] = .{ .old = layout.names.items.len - 1 };
        try self.replace(layout.names, names);
        try self.replace(layout.rows, rows);
    }

    /// Replaces the list with one holding `order`, taking in the edits inside it
    fn replace(self: *Writing, l: Layout.List, order: []const list.Item) Error!void {
        const edits = &self.edits[@backingInt(l.part)];
        edit.sort(edits.items);
        const region = try list.relist(self.arena, self.text(l.part), l, order, edits.items);
        var k: usize = 0;
        for (edits.items) |e| {
            // relist applied those within it
            if (e.start >= region.start and e.end <= region.end) continue;
            edits.items[k] = e;
            k += 1;
        }
        edits.shrinkRetainingCapacity(k);
        try edits.append(self.arena, region);
    }

    /// Whether the row leaves out its maximum of 100; C's only with a
    /// minimum of 0, as its missing maximum is 0 otherwise
    fn omitsMaximum(self: *const Writing, c: *const Form.Control) bool {
        return c.maximum == 100 and (self.source.language == .zig or c.minimum == 0);
    }

    /// A new control's row, in the order the designer writes fields
    fn newRow(self: *Writing, c: *const Form.Control) error{OutOfMemory}![]const u8 {
        var out: Writer.Allocating = .init(self.arena);
        const w = &out.writer;
        (switch (self.source.language) {
            .zig => w.writeAll(".{ "),
            .c => w.print("[{s}] = {{ ", .{c.name}),
        }) catch return error.OutOfMemory;
        var first = true;
        for ([_]Field{ .kind, .text, .x, .y, .width, .height, .disabled, .hidden, .read_only, .password, .multiline, .default_button, .sorted, .alignment, .anchor, .dock, .pages, .page_count, .tab, .page, .minimum, .maximum, .value, .click, .change, .select, .double_click, .got_focus, .lost_focus, .key_down, .character }) |f| {
            const omitted = switch (f) {
                .text => c.text.len == 0,
                inline .disabled, .hidden, .read_only, .password, .multiline, .default_button, .sorted => |flag| !c.flags.contains(@field(kinds.Flag, @tagName(flag))),
                .alignment => c.alignment == .left,
                .anchor => c.anchor.isDefault(),
                .dock => c.dock == .none,
                .pages => c.pages.len == 0,
                .page_count => c.pages.len == 0 or self.source.language == .zig,
                .tab => c.tab.len == 0,
                .page => c.page == 0,
                .minimum => c.minimum == 0,
                .maximum => self.omitsMaximum(c),
                .value => c.value == 0,
                inline .click, .change, .select, .double_click, .got_focus, .lost_focus, .key_down, .character => |e| c.handlers.get(@field(kinds.Event, @tagName(e))).len == 0,
                else => false,
            };
            if (omitted) continue;
            w.print("{s}.{t} = {s}", .{ if (first) "" else ", ", f, try self.value(f, c) }) catch return error.OutOfMemory;
            first = false;
        }
        w.writeAll(" }") catch return error.OutOfMemory;
        return out.written();
    }

    /// The edits of the form's own fields
    fn description(self: *Writing, old: *const Form, new: *const Form) Error!void {
        const init = &self.source.layout.description;
        if (!std.mem.eql(u8, old.title, new.title)) {
            var out: Writer.Allocating = .init(self.arena);
            literal.string(&out.writer, self.source.language, new.title) catch return error.OutOfMemory;
            try self.set(init, .title, out.written());
        }
        if (old.width != new.width) try self.set(init, .width, try self.print("{d}", .{new.width}));
        if (old.height != new.height) try self.set(init, .height, try self.print("{d}", .{new.height}));
        if (old.min_width != new.min_width) try self.set(init, .min_width, if (new.min_width == 0) null else try self.print("{d}", .{new.min_width}));
        if (old.min_height != new.min_height) try self.set(init, .min_height, if (new.min_height == 0) null else try self.print("{d}", .{new.min_height}));
        for (std.enums.values(kinds.FormEvent)) |event| {
            const now = new.handlers.get(event);
            if (std.mem.eql(u8, old.handlers.get(event), now)) continue;
            var out: Writer.Allocating = .init(self.arena);
            if (now.len != 0) literal.handler(&out.writer, self.source.language, now) catch return error.OutOfMemory;
            try self.set(init, formEventField(event), if (now.len == 0) null else out.written());
        }
        try self.tabOrder(old, new);
        try self.menu(old, new);
    }

    /// The menu, written again whole when it changed, and C's count
    fn menu(self: *Writing, old: *const Form, new: *const Form) Error!void {
        if (menus.same(old.menu, new.menu)) return;
        if (self.source.layout.menu_comments) return error.CommentInMenu;
        const init = &self.source.layout.description;
        const c = self.source.language == .c;
        if (new.menu.len == 0) {
            try self.set(init, .menu, null);
            if (c) try self.set(init, .menu_count, null);
            return;
        }
        const t = self.text(init.part);
        const indent = if (init.entries.len != 0) list.indentAt(t, init.entries[0].whole.start) else "    ";
        try self.set(init, .menu, try write_menu.value(self.arena, self.source.language, new.menu, indent));
        if (c) try self.set(init, .menu_count, try self.print("{d}", .{write_menu.topCount(new.menu)}));
    }

    /// The edits of the tab order: its list, in place, and C's count
    fn tabOrder(self: *Writing, old: *const Form, new: *const Form) Error!void {
        const layout = &self.source.layout;
        const init = &layout.description;
        const c = self.source.language == .c;
        const order = new.tab_order orelse {
            if (old.tab_order == null) return;
            try self.set(init, .tab_order, null);
            if (c) try self.set(init, .tab_count, null);
            return;
        };
        const was = old.tab_order orelse return self.newTabOrder(new, order);
        const names = layout.tab_order orelse return self.newTabOrder(new, order);
        for (was, layout.tab_names) |id, name| {
            const before = old.byId(id) orelse continue;
            const now = new.byId(id) orelse continue;
            if (!std.mem.eql(u8, before.name, now.name)) try self.add(names.part, .{ .start = name.start, .end = name.end, .text = now.name });
        }
        if (std.mem.eql(u32, was, order)) return;
        const items = try self.arena.alloc(list.Item, order.len);
        for (order, items) |id, *item| {
            item.* = if (std.mem.findScalar(u32, was, id)) |k| .{ .old = k } else .{ .new = try self.tabItem(new, id) };
        }
        try self.replace(names, items);
        if (c and was.len != order.len) try self.set(init, .tab_count, try self.print("{d}", .{order.len}));
    }

    /// Writes the tab order whole, as a field the description did not have
    fn newTabOrder(self: *Writing, new: *const Form, order: []const u32) Error!void {
        const init = &self.source.layout.description;
        var out: Writer.Allocating = .init(self.arena);
        const w = &out.writer;
        (switch (self.source.language) {
            .zig => w.writeAll(read_zig.tab_order_function ++ "(Control, &.{ "),
            .c => w.writeAll("(const int[]){"),
        }) catch return error.OutOfMemory;
        for (order, 0..) |id, k| w.print("{s}{s}", .{ if (k == 0) "" else ", ", try self.tabItem(new, id) }) catch return error.OutOfMemory;
        w.writeAll(if (self.source.language == .zig) " })" else "}") catch return error.OutOfMemory;
        try self.set(init, .tab_order, out.written());
        if (self.source.language == .c) try self.set(init, .tab_count, try self.print("{d}", .{order.len}));
    }

    /// A control's name as the tab order lists it: Zig's `.name`, C's `NAME`
    fn tabItem(self: *Writing, form: *const Form, id: u32) error{OutOfMemory}![]const u8 {
        // the form has no Form.problem, so its tab order names its controls
        const name = if (form.byId(id)) |control| control.name else "";
        return switch (self.source.language) {
            .zig => self.print(".{s}", .{name}),
            .c => name,
        };
    }

    /// C: declares in the header each handler the form now names, and takes
    /// out the declarations of those it named and names no more
    fn prototypes(self: *Writing, old: *const Form, new: *const Form) error{OutOfMemory}!void {
        const layout = &self.source.layout;
        var added: Writer.Allocating = .init(self.arena);
        var seen: std.StringArrayHashMapUnmanaged(void) = .empty;
        var uses = new.handlerUses();
        while (uses.next()) |use| {
            if ((try seen.getOrPut(self.arena, use.name)).found_existing) continue;
            if (declared(layout.prototypes, use.name)) continue;
            declaration(&added.writer, use) catch return error.OutOfMemory;
        }
        for (layout.prototypes) |p| {
            // only those of the form's handlers, and as each is now
            const was = old.signatureOf(p.name) orelse continue;
            const now = new.signatureOf(p.name) orelse {
                try self.add(.header, .{ .start = p.line.start, .end = p.line.end, .text = "" });
                continue;
            };
            if (now == was) continue;
            var line: Writer.Allocating = .init(self.arena);
            declaration(&line.writer, .{ .name = p.name, .signature = now }) catch return error.OutOfMemory;
            try self.add(.header, .{ .start = p.line.start, .end = p.line.end, .text = line.written() });
        }
        if (added.written().len != 0) {
            const block = if (layout.prototypes.len == 0) try self.print("\n{s}", .{added.written()}) else added.written();
            try self.add(.header, .{ .start = layout.prototype_anchor, .end = layout.prototype_anchor, .text = block });
        }
    }
};

/// The row's field that names the handler of `event`, of the same name
fn eventField(event: kinds.Event) Field {
    return switch (event) {
        inline else => |e| @field(Field, @tagName(e)),
    };
}

/// The description's field that names the handler of `event`, of the same name
fn formEventField(event: kinds.FormEvent) Field {
    return switch (event) {
        inline else => |e| @field(Field, @tagName(e)),
    };
}

/// The row's field that holds `flag`, of the same name
fn flagField(flag: kinds.Flag) Field {
    return switch (flag) {
        inline else => |f| @field(Field, @tagName(f)),
    };
}

fn declared(prototypes: []const Layout.Prototype, function: []const u8) bool {
    for (prototypes) |p| {
        if (std.mem.eql(u8, p.name, function)) return true;
    }
    return false;
}

/// C: the declaration of a handler, by what it takes and gives
fn declaration(w: *Writer, use: Form.HandlerUse) Writer.Error!void {
    const t = read_c.instance_type;
    switch (use.signature) {
        .plain => try w.print("void {s}({s} *form);\n", .{ use.name, t }),
        .close => try w.print("bool {s}({s} *form);\n", .{ use.name, t }),
        .key => try w.print("bool {s}({s} *form, UINT key);\n", .{ use.name, t }),
        .character => try w.print("bool {s}({s} *form, WCHAR character);\n", .{ use.name, t }),
    }
}

/// Whether the struct literal's fields stand on lines of their own
fn isMultiline(text: []const u8, init: *const Layout.Init) bool {
    if (init.entries.len < 2) return false;
    const first = init.entries[0].whole.start;
    const last = init.entries[init.entries.len - 1].whole.start;
    return std.mem.findScalar(u8, text[first..last], '\n') != null;
}
