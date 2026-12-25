//! Tests: a C document's colors from its captures, and a Zig document's
//! new lines indented by its grammar.

const std = @import("std");
const text = @import("rstd").text;
const code_colors = @import("../code_colors.zig");
const documents = @import("../documents.zig");
const editor = @import("../../ui/__root__.zig").editor;

const testing = std.testing;

fn colorAt(spans: []const editor.Span, at: u64) ?editor.CodeColor {
    for (spans) |s| if (s.range.min <= at and at < s.range.max) return s.color;
    return null;
}

test "ide code colors: names, and a C file's spans" {
    try testing.expectEqual(editor.CodeColor.keyword, code_colors.colorOf("keyword.import").?);
    try testing.expectEqual(editor.CodeColor.local, code_colors.colorOf("variable.parameter").?);
    try testing.expect(code_colors.colorOf("variable") == null);
    try testing.expect(code_colors.colorOf("keywords") == null);

    var docs: documents.Documents = .init(testing.allocator);
    defer docs.deinit();
    const src = "#define MAX 4\nint f(void) { return MAX; } // done\n";
    const d = try docs.adopt("a.c", try testing.allocator.dupe(u8, src));
    const h = code_colors.highlighter(d) orelse return error.TestUnexpectedResult;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const spans = try h.spans(h.ctx, arena.allocator(), &d.buf, .{ .min = 0, .max = d.buf.len() });
    const at = struct {
        fn f(s: []const u8, needle: []const u8) u64 {
            return std.mem.find(u8, s, needle) orelse unreachable;
        }
    }.f;
    try testing.expectEqual(editor.CodeColor.keyword, colorAt(spans, at(src, "return")).?);
    try testing.expectEqual(editor.CodeColor.type, colorAt(spans, at(src, "int")).?);
    try testing.expectEqual(editor.CodeColor.comment, colorAt(spans, at(src, "// done")).?);
    // the constant's pattern comes first in tree-sitter-c's query, and keeps it
    try testing.expectEqual(editor.CodeColor.numeric, colorAt(spans, at(src, "MAX;")).?);
    try testing.expect(code_colors.highlighter(try docs.adopt("a.txt", try testing.allocator.dupe(u8, "x"))) == null);
}

test "ide code colors: a Markdown fence's code" {
    var queries: @import("../../syntax/__root__.zig").Queries = .init(testing.allocator);
    defer queries.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const spans = try code_colors.ofText(arena.allocator(), &queries, "zig", "const x = 1;");
    try testing.expectEqual(editor.CodeColor.keyword, colorAt(spans, 0) orelse return error.NoColor);
    try testing.expectEqual(editor.CodeColor.numeric, colorAt(spans, 10) orelse return error.NoColor);
    try testing.expectEqual(0, (try code_colors.ofText(arena.allocator(), &queries, "python", "x = 1")).len);
    try testing.expectEqual(0, (try code_colors.ofText(arena.allocator(), &queries, "", "x")).len);
}

test "ide code colors: a Markdown document, its fences in their languages" {
    var docs: documents.Documents = .init(testing.allocator);
    defer docs.deinit();
    const src = "# Head\n\nplain *slanted* **strong** `code` [name](http://a.b)\n\n> ```zig\n> const x = 1;\n> fn y() void {}\n> ```\n\n```unknown\nconst z\n```\n";
    const d = try docs.adopt("a.md", try testing.allocator.dupe(u8, src));
    const h = code_colors.highlighter(d) orelse return error.TestUnexpectedResult;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const all: text.Range = .{ .min = 0, .max = d.buf.len() };
    const spans = try h.spans(h.ctx, arena.allocator(), &d.buf, all);
    const Want = struct { []const u8, ?editor.CodeColor };
    for ([_]Want{
        .{ "Head", .symbol },  .{ "plain", null },    .{ "slanted", .local }, .{ "strong", .type },
        .{ "code`", .string }, .{ "name", .symbol },  .{ "http", .meta },     .{ "const x", .keyword },
        .{ "1;", .numeric },   .{ "fn y", .keyword }, .{ "const z", null },
        // the quote's mark within the code
          .{ "> fn", .delimiter_or_operator },
    }) |w| try testing.expectEqual(w[1], colorAt(spans, std.mem.find(u8, src, w[0]) orelse return error.NoText));
    // a range that starts within the fence has the same colors
    const from = std.mem.find(u8, src, "x = 1") orelse return error.NoText;
    const part = try h.spans(h.ctx, arena.allocator(), &d.buf, .{ .min = from, .max = d.buf.len() });
    for (from..src.len) |at| try testing.expectEqual(colorAt(spans, at), colorAt(part, at));
}

test "ide code colors: Return indents a Zig block by its grammar" {
    var docs: documents.Documents = .init(testing.allocator);
    defer docs.deinit();
    const src = "fn f() void {\n    if (x) {}\n}\n";
    const d = try docs.adopt("a.zig", try testing.allocator.dupe(u8, src));
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ind = code_colors.indenter(d) orelse return error.TestUnexpectedResult;
    // inside `if (x) {}`, between the braces
    const at = (std.mem.find(u8, src, "{}") orelse return error.TestUnexpectedResult) + 1;
    try d.buf.setSelections(&.{.at(at)}, 0);
    const ev: @import("../../ui/core/__root__.zig").Event = .{ .kind = .text, .string = "\n" };
    _ = try editor.keys.apply(arena.allocator(), &d.buf, &ev, .{ .indenter = ind });
    const now = try d.buf.slice(arena.allocator(), .{ .min = 0, .max = d.buf.len() });
    try testing.expectEqualStrings("fn f() void {\n    if (x) {\n        }\n}\n", now);
}
