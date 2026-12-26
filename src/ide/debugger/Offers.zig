//! The names offered while an expression is typed (#873), in Watch, in a
//! value, in a breakpoint's condition and address, and for Go To Address
//! and Add Breakpoint: the editor's completion list under the field. The
//! field says each frame what it has (`field`); the list is built first in
//! the next frame (`build`), as the editor's is, so that it takes its keys
//! before the field. Tab takes the first name or the one gone to with the
//! arrows, Return only one gone to, so that what was typed can be entered
//! as it is.

const std = @import("std");
const rstd = @import("rstd");
const eval = @import("../../debug/eval/__root__.zig");
const ui = @import("../../ui/__root__.zig");
const query_bar = @import("../query_bar.zig");
const Frame = @import("../Frame.zig");
const watch_views = @import("watch/views.zig");

const Allocator = std.mem.Allocator;
const complete = eval.complete;
const completion_list = ui.editor.completion_list;
const core = ui.core;

const Offers = @This();

arena: std.heap.ArenaAllocator,
/// The field, 0 for none, and its text and cursor when last seen.
id: u64 = 0,
text: std.ArrayList(u8) = .empty,
cursor: u64 = 0,
/// The field was built since the last `build`.
asked: bool = false,
open: bool = false,
items: []const complete.Item = &.{},
/// Where the name typed begins.
start: usize = 0,
list: completion_list.List = .{ .optional = true },
/// The place under the field.
anchor: core.PointF32 = .zero,
/// The name chosen, for the field to take.
chosen: ?usize = null,

pub fn init(gpa: Allocator) Offers {
    return .{ .arena = .init(gpa) };
}

pub fn deinit(self: *Offers) void {
    self.text.deinit(self.arena.child_allocator);
    self.arena.deinit();
}

pub fn close(self: *Offers) void {
    self.open = false;
    self.items = &.{};
    self.chosen = null;
}

fn keep(self: *Offers, edit: *const ui.widgets.Edit) Allocator.Error!void {
    self.text.clearRetainingCapacity();
    try self.text.appendSlice(self.arena.child_allocator, edit.text());
    self.cursor = edit.cursor;
}

/// The field `id`, built with `edit`, in which `c` evaluates what is typed.
pub fn field(self: *Offers, s: *core.State, c: *eval.Ctx, id: u64, edit: *ui.widgets.Edit, rect: core.Bounds) core.Error!void {
    self.asked = true;
    self.anchor = .{ .x = rect.min.x, .y = rect.max.y };
    // a field begun with a text has it selected, one begun by typing has not
    var typed = edit.len != 0 and edit.cursor == edit.len and edit.mark == edit.len;
    if (self.id == id) {
        if (self.chosen) |i| {
            put(edit, self.start, self.items[i].text);
            self.close();
            s.is_animating = true;
            return self.keep(edit);
        }
        typed = !std.mem.eql(u8, edit.text(), self.text.items);
        if (!typed and edit.cursor == self.cursor) return;
    }
    self.id = id;
    try self.keep(edit);
    self.close();
    if (!typed or edit.cursor != edit.mark) return;
    try self.find(c);
    if (self.open) s.is_animating = true;
}

/// Looks for the names of the text kept, and opens the list where there
/// are any but the one typed.
fn find(self: *Offers, c: *eval.Ctx) core.Error!void {
    _ = self.arena.reset(.retain_capacity);
    const a = self.arena.allocator();
    const place = try complete.placeAt(a, self.text.items, @intCast(self.cursor)) orelse return;
    if (place.start == place.end and place.base.len == 0) return;
    const got = try complete.names(c, a, self.text.items, place);
    const items = got.items;
    if (items.len == 0) return;
    if (items.len == 1 and std.mem.eql(u8, items[0].text, self.text.items[got.start..place.end])) return;
    self.items = items;
    self.start = got.start;
    self.list = .{ .optional = true, .cursor = .{ 0, 0 } };
    self.open = true;
}

/// `text` in place of what `edit` has from `start` to its cursor, as far as
/// it has room.
fn put(edit: *ui.widgets.Edit, start: usize, text: []const u8) void {
    const cursor: usize = @intCast(@min(edit.cursor, edit.len));
    const tail = edit.len - cursor;
    if (start > cursor or start + text.len + tail > edit.buffer.len) return;
    @memmove(edit.buffer[start + text.len ..][0..tail], edit.buffer[cursor..][0..tail]);
    @memcpy(edit.buffer[start..][0..text.len], text);
    edit.len = start + text.len + tail;
    edit.cursor = start + text.len;
    edit.mark = edit.cursor;
}

/// The list, within `window`, while the field was there in the last frame.
pub fn build(self: *Offers, s: *core.State, window: core.Bounds, fonts: completion_list.Fonts) core.Error!void {
    if (!self.asked) {
        self.id = 0;
        self.close();
    }
    self.asked = false;
    if (!self.open) return;
    const rows = try s.buildArena().alloc(completion_list.Row, self.items.len);
    for (rows, self.items) |*r, i| r.* = .{ .label = i.name, .detail = if (i.type.len != 0) i.type else @tagName(i.kind) };
    const needle = self.text.items[self.start..@intCast(self.cursor)];
    var outcome = completion_list.keys(s, &self.list, rows.len);
    if (outcome == .none) outcome = try completion_list.build(s, &self.list, rows, needle, self.anchor, window, fonts);
    switch (outcome) {
        .none => {},
        .canceled => self.close(),
        .chosen => |i| {
            self.chosen = i;
            self.open = false;
            s.is_animating = true;
        },
    }
}

/// `field` of tab `id`'s query row `q`, where it takes an expression.
pub fn query(fr: *Frame, s: *core.State, id: u64, q: *query_bar.Query) core.Error!void {
    if (!q.open or q.contents_focused or (q.kind != .goto_address and q.kind != .add_breakpoint)) return;
    const tables = &fr.debugger.tables;
    const c = try tables.evaluator.scope(s.build_index, watch_views.inputOf(fr));
    try tables.offers.field(s, c, idOf(id, @tagName(q.kind)), &q.edit, q.edit_rect);
}

/// A field's number, of tab `tab` and what the field is there.
pub fn idOf(tab: u64, what: []const u8) u64 {
    return std.hash.Wyhash.hash(tab, what) | 1;
}

test {
    _ = @import("_test/offers.zig");
}
