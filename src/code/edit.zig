//! An edit of a text: a span replaced by new text

const std = @import("std");

const Writer = std.Io.Writer;

pub const Edit = struct {
    start: u32,
    end: u32,
    text: []const u8,
};

/// Sorts `edits` by where they start, an insertion before a replacement
/// that starts where it is, keeping the order of those at one place
pub fn sort(edits: []Edit) void {
    std.sort.insertion(Edit, edits, {}, before);
}

fn before(_: void, a: Edit, b: Edit) bool {
    return a.start < b.start or (a.start == b.start and a.end < b.end);
}

/// Writes `text[start..end]` with the edits that lie within it applied.
/// `edits` are sorted and do not overlap; one that does is a bug of the writer.
pub fn render(writer: *Writer, text: []const u8, start: u32, end: u32, edits: []const Edit) Writer.Error!void {
    var at = start;
    for (edits) |e| {
        if (e.start < start or e.end > end) continue;
        std.debug.assert(e.start >= at);
        try writer.writeAll(text[at..e.start]);
        try writer.writeAll(e.text);
        at = e.end;
    }
    try writer.writeAll(text[at..end]);
}

/// `text` with `edits` applied, allocated in `arena`
pub fn apply(arena: std.mem.Allocator, text: []const u8, edits: []Edit) error{OutOfMemory}![]const u8 {
    sort(edits);
    var out: Writer.Allocating = .init(arena);
    render(&out.writer, text, 0, @intCast(text.len), edits) catch return error.OutOfMemory;
    return out.written();
}
