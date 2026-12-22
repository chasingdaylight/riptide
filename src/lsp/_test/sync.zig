//! Tests: a document's changes as one replacement, applied back.

const std = @import("std");
const lsp = @import("rstd").lsp;
const apply = @import("apply.zig").apply;
const sync = @import("../sync.zig");

const testing = std.testing;

test "lsp sync: changes found and applied back" {
    const gpa = testing.allocator;
    const cases = [_][2][]const u8{
        .{ "one\ntwo\nthree\n", "one\ntwo and more\nthree\n" },
        .{ "one\ntwo\nthree\n", "one\nthree\n" },
        .{ "abc", "xabcx" }, // cspell:ignore xabcx
        .{ "", "new\n" },
        .{ "gone", "" },
        .{ "a\u{e9}b\u{1F600}c\n", "a\u{e8}b\u{1F600}c\nd" },
        .{ "aaaa", "aaaaaa" },
        .{ "a\r\nb", "a\r" },
        .{ "a\r\nb", "a\rx\nb" },
    };
    for (cases) |c| {
        const ch = sync.change(c[0], c[1]) orelse return error.TestExpectedChange;
        const back = try apply(gpa, c[0], ch);
        defer gpa.free(back);
        try testing.expectEqualStrings(c[1], back);
    }
    try testing.expect(sync.change("same", "same") == null);
    // the range is in the old text's lines and UTF-16 characters
    const ch = sync.change("x\n\u{1F600}y", "x\n\u{1F600}z") orelse return error.TestExpectedChange;
    try testing.expectEqual(lsp.types.Position{ .line = 1, .character = 2 }, (ch.range orelse return error.TestExpectedRange).start);
    try testing.expectEqualStrings("z", ch.text);
    // never within a line break
    const crlf = sync.change("a\r\nb", "a\r") orelse return error.TestExpectedChange;
    try testing.expectEqual(lsp.types.Position{ .line = 0, .character = 1 }, (crlf.range orelse return error.TestExpectedRange).start);
}
