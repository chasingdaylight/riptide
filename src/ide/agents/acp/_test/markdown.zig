//! Tests: an agent's Markdown as lines (#524): broken at words, across
//! styles, and inside a word too wide; code broken anywhere, with its
//! colors and its indentation; the lines kept until the text changes.

const std = @import("std");
const editor = @import("../../../../ui/__root__.zig").editor;
const markdown = @import("../markdown.zig");

const testing = std.testing;
const Allocator = std.mem.Allocator;

/// Each character one wide.
fn width(_: ?*anyopaque, text: []const u8, _: markdown.Style, _: u8) Allocator.Error!f32 {
    return @floatFromInt(std.unicode.utf8CountCodepoints(text) catch text.len);
}

fn keyword(_: *anyopaque, arena: Allocator, language: []const u8, code: []const u8) Allocator.Error![]const editor.Span {
    if (!std.mem.eql(u8, language, "zig")) return &.{};
    const at = std.mem.find(u8, code, "const") orelse return &.{};
    return arena.dupe(editor.Span, &.{.{ .range = .{ .min = at, .max = at + 5 }, .color = .keyword }});
}

fn expectTexts(arena: Allocator, expected: []const []const u8, got: []const markdown.Line) !void {
    var texts: std.ArrayList([]const u8) = .empty;
    for (got) |l| try texts.append(arena, try l.text(arena));
    try testing.expectEqualDeep(expected, texts.items);
}

test "ide agents acp markdown: lines broken to the width" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const ten: markdown.Measure = .{ .max = 10, .indent = 2, .func = width };
    // a word of two styles stays whole
    const words = try markdown.lines(a, "one two **three**four five", ten, null);
    try expectTexts(a, &.{ "one two", "threefour", "five" }, words);
    try testing.expectEqual(2, words[1].pieces.len);
    try testing.expect(words[1].pieces[0].style.strong and !words[1].pieces[1].style.strong);
    try expectTexts(a, &.{ "a", "0123456789", "01234", "b", "c" }, try markdown.lines(a, "a 012345678901234  \nb\\\nc", ten, null));
    // the mark on the item's first line, which the indentation narrows
    const item = try markdown.lines(a, "- one two three", ten, null);
    try expectTexts(a, &.{ "one two", "three" }, item);
    try testing.expectEqualStrings("\u{2022}", item[0].marker);
    try testing.expectEqualStrings("", item[1].marker);
    try testing.expectEqual(1, item[1].lists);
    // characters are not cut
    try expectTexts(a, &.{ "\u{e9}\u{e9}\u{e9}\u{e9}\u{e9}\u{e9}\u{e9}\u{e9}\u{e9}\u{e9}", "\u{e9}" }, try markdown.lines(a, "\u{e9}\u{e9}\u{e9}\u{e9}\u{e9}\u{e9}\u{e9}\u{e9}\u{e9}\u{e9}\u{e9}", ten, null));
}

test "ide agents acp markdown: code in its colors" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var none: u8 = 0;
    const colorer: markdown.Colorer = .{ .ctx = &none, .func = keyword };
    const got = try markdown.lines(a, "```zig\n{\n  const x = 1;\n\n}\n```", .{ .max = 10, .func = width }, colorer);
    try expectTexts(a, &.{ "{", "  const x ", "= 1;", "", "}" }, got);
    try testing.expectEqual(editor.CodeColor.keyword, got[1].pieces[1].color orelse return error.NoColor);
    try testing.expect(got[1].pieces[2].color == null);
    for (got) |l| try testing.expect(l.kind == .code);
}

test "ide agents acp markdown: lines kept while the text stays" {
    var cache: markdown.Cache = .init(testing.allocator);
    defer cache.deinit();
    const first = try cache.get(1, "one", 0, .{}, null);
    try testing.expectEqual(first.ptr, (try cache.get(1, "one", 0, .{}, null)).ptr);
    _ = try cache.get(2, "two", 0, .{}, null);
    const more = try cache.get(1, "one\n\ntwo", 0, .{}, null);
    try testing.expectEqual(3, more.len);
}
