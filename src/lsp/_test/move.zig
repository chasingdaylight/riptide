//! Tests: the places after a document's change moved with their text.

const std = @import("std");
const types = @import("rstd").lsp.types;
const sync = @import("../sync.zig");
const Move = @import("../Move.zig");

const testing = std.testing;

/// The range of `word`, the only one in `text`.
fn rangeOf(text: []const u8, word: []const u8) !types.Range {
    const at = std.mem.find(u8, text, word) orelse return error.TestWordMissing;
    return .{ .start = types.positionOf(text, at), .end = types.positionOf(text, at + word.len) };
}

test "lsp move: a range stays on its word through a change" {
    const cases = [_][2][]const u8{
        // a line above, taken out above, and text before it on its line
        .{ "a\nb = bad;\n", "new\na\nb = bad;\n" },
        .{ "a\nb = bad;\n", "b = bad;\n" },
        .{ "a\nb = bad;\n", "a\nlong = bad;\n" },
        .{ "a\n\u{1F600} bad\n", "a\n\u{1F600}\u{1F600} bad\n" },
        // its line broken before it, and joined with the one above
        .{ "a b = bad;\n", "a\n b = bad;\n" },
        .{ "a\nb = bad;\n", "a b = bad;\n" },
        // after it, and typed at its end
        .{ "bad\nc\n", "bad\nmore\nc\n" },
        .{ "bad;\n", "bad();\n" },
        // two cursors, one above and one below
        .{ "a\nbad\nc\n", "ax\nbad\ncx\n" },
    };
    for (cases) |c| {
        const m = Move.of(sync.change(c[0], c[1]) orelse return error.TestExpectedChange) orelse return error.TestExpectedMove;
        try testing.expectEqual(try rangeOf(c[1], "bad"), m.range(try rangeOf(c[0], "bad")));
    }
    // its line taken out: the place it was taken out of, empty
    const m = Move.of(sync.change("a\nbad\nc\n", "a\nc\n") orelse return error.TestExpectedChange) orelse return error.TestExpectedMove;
    const at: types.Position = .{ .line = 1, .character = 0 };
    try testing.expectEqual(types.Range{ .start = at, .end = at }, m.range(try rangeOf("a\nbad\nc\n", "bad")));
}
