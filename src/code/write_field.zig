//! Setting a field of a struct literal in place: its value replaced, the
//! field added after those that come before it, or taken out.

const std = @import("std");

const Layout = @import("Layout.zig");
const edit = @import("edit.zig");
const list = @import("list.zig");
const read = @import("read.zig");

const Edit = edit.Edit;
const Field = Layout.Field;

/// Adds to `edits` what gives `field` of the struct literal `init`, in
/// `text`, the value `to`, or takes it out when `to` is null
pub fn set(arena: std.mem.Allocator, text: []const u8, edits: *std.ArrayList(Edit), init: *const Layout.Init, field: Field, to: ?[]const u8) error{OutOfMemory}!void {
    const lines = isMultiline(text, init);
    for (init.entries, 0..) |*entry, at| {
        if (entry.field != field) continue;
        if (to) |v| return edits.append(arena, .{ .start = entry.value.start, .end = entry.value.end, .text = v });
        // take the field out
        if (lines) return edits.append(arena, .{ .start = read.lineStart(text, entry.whole.start), .end = read.lineEnd(text, entry.whole.end), .text = "" });
        if (at > 0) return edits.append(arena, .{ .start = init.entries[at - 1].value.end, .end = entry.value.end, .text = "" });
        const end = if (init.entries.len > 1) init.entries[1].whole.start else entry.whole.end;
        return edits.append(arena, .{ .start = entry.whole.start, .end = end, .text = "" });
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
            if (!list.commaAfter(text, a.value.end) and !has(edits.items, comma)) try edits.append(arena, comma);
            const at = read.lineEnd(text, a.whole.end);
            return edits.append(arena, .{ .start = at, .end = at, .text = try arena.print("{s}.{t} = {s},\n", .{ list.indentAt(text, a.whole.start), field, v }) });
        }
        const first = init.entries[0].whole.start;
        const at = read.lineStart(text, first);
        return edits.append(arena, .{ .start = at, .end = at, .text = try arena.print("{s}.{t} = {s},\n", .{ list.indentAt(text, first), field, v }) });
    }
    if (after) |a| return edits.append(arena, .{ .start = a.value.end, .end = a.value.end, .text = try arena.print(", .{t} = {s}", .{ field, v }) });
    if (init.entries.len == 0) return edits.append(arena, .{ .start = init.open, .end = init.open, .text = try arena.print(" .{t} = {s} ", .{ field, v }) });
    const first = init.entries[0].whole.start;
    return edits.append(arena, .{ .start = first, .end = first, .text = try arena.print(".{t} = {s}, ", .{ field, v }) });
}

fn has(edits: []const Edit, e: Edit) bool {
    for (edits) |o| {
        if (o.start == e.start and o.end == e.end and std.mem.eql(u8, o.text, e.text)) return true;
    }
    return false;
}

/// Whether the struct literal's fields stand on lines of their own: a line
/// break between each and the next
fn isMultiline(text: []const u8, init: *const Layout.Init) bool {
    if (init.entries.len < 2) return false;
    for (init.entries[0 .. init.entries.len - 1], init.entries[1..]) |a, b| {
        if (std.mem.findScalar(u8, text[a.whole.end..b.whole.start], '\n') == null) return false;
    }
    return true;
}
