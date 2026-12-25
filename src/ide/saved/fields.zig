//! A field being edited and a view's query row as plain data (#787). What
//! is typed is in a buffer beside them, which is given back its text.

const std = @import("std");
const ui = @import("../../ui/__root__.zig");
const query_bar = @import("../query_bar.zig");

const Edit = ui.widgets.Edit;

/// `ui.widgets.Edit`, with its text.
pub const Field = struct {
    text: []const u8 = "",
    cursor: u64 = 0,
    mark: u64 = 0,

    /// `edit` of the text in `buf`.
    pub fn take(edit: *const Edit, buf: []const u8) Field {
        return .{ .text = buf[0..@min(edit.len, buf.len)], .cursor = edit.cursor, .mark = edit.mark };
    }

    /// The edit of this text, cut to fit, in `buf`.
    pub fn make(self: *const Field, buf: []u8) Edit {
        const n = copy(buf, self.text);
        return .{ .buffer = buf, .len = n, .cursor = @min(self.cursor, n), .mark = @min(self.mark, n) };
    }
};

/// `query_bar.Query`.
pub const Query = struct {
    open: bool = false,
    kind: query_bar.Kind = .search,
    contents_focused: bool = false,
    field: Field = .{},
    needle: []const u8 = "",
    with: []const u8 = "",

    pub fn take(q: *const query_bar.Query) Query {
        return .{
            .open = q.open,
            .kind = q.kind,
            .contents_focused = q.contents_focused,
            .field = .take(&q.edit, &q.input),
            .needle = q.needle(),
            .with = q.with(),
        };
    }

    /// Fills `q`, which must stay where it is.
    pub fn put(self: *const Query, q: *query_bar.Query) void {
        q.open = self.open;
        q.kind = self.kind;
        q.contents_focused = self.contents_focused;
        q.edit = self.field.make(&q.input);
        q.needle_len = copy(&q.needle_buf, self.needle);
        q.with_len = copy(&q.with_buf, self.with);
    }
};

/// Puts `text` in `buf`, cut to fit but not within a character; its length there.
pub fn copy(buf: []u8, text: []const u8) usize {
    var n = @min(buf.len, text.len);
    while (n < text.len and n > 0 and text[n] & 0xc0 == 0x80) n -= 1;
    @memcpy(buf[0..n], text[0..n]);
    return n;
}
