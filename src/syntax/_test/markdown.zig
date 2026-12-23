//! Tests: Markdown read into blocks (riptide#524): headings, lists and
//! their marks, quotes, fences, tables and rules; the styles of a
//! paragraph; and text that is no Markdown, or not all there yet.

const std = @import("std");
const markdown = @import("../markdown.zig");

const testing = std.testing;
const Allocator = std.mem.Allocator;

/// The blocks as text: each on a line with its marks, a style as a letter
/// before its text in braces.
fn shown(arena: Allocator, source: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (try markdown.read(arena, source)) |b| {
        try out.appendNTimes(arena, '>', b.quotes);
        try out.appendNTimes(arena, '-', b.lists);
        if (b.marker.len != 0) try out.print(arena, "[{s}]", .{b.marker});
        if (b.kind != .paragraph) try out.print(arena, "{t}", .{b.kind});
        if (b.level != 0) try out.print(arena, "{d}", .{b.level});
        if (b.language.len != 0) try out.print(arena, " {s}", .{b.language});
        try out.append(arena, ':');
        try out.appendSlice(arena, b.text);
        for (b.spans) |s| {
            const st = s.style;
            const marks = [_]struct { bool, u8 }{ .{ st.strong, 's' }, .{ st.emphasis, 'e' }, .{ st.strike, 'x' }, .{ st.code, 'c' }, .{ st.link, 'l' }, .{ st.aside, 'a' } };
            var plain = true;
            for (marks) |m| if (m[0]) {
                try out.append(arena, m[1]);
                plain = false;
            };
            if (plain) try out.appendSlice(arena, s.text) else try out.print(arena, "{{{s}}}", .{s.text});
        }
        try out.append(arena, '\n');
    }
    return out.items;
}

fn expect(expected: []const u8, source: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    try testing.expectEqualStrings(expected, try shown(arena_state.allocator(), source));
}

test "syntax markdown: blocks" {
    try expect(
        \\heading1:Head e{one}
        \\gap:
        \\:Text.
        \\gap:
        \\heading2:Under
        \\gap:
        \\rule:
        \\
    , "# Head *one*\nText.\n\nUnder\n---\n\n***\n");
    try expect("code zig:const x = 1;\n\nfn f() void {}\n", "```zig\nconst x = 1;\n\nfn f() void {}\n```\n");
    try expect("code:a\n  b\n", "    a\n      b\n");
    try expect("table:a  | bb\n---+----\n1  | two\n\u{e9}t | 3\n", "| a | bb |\n|---|:-:|\n| 1 | **two** |\n| \u{e9}t | 3 |\n");
    try expect(":<div>\n</div>\n", "<div>\n</div>\n");
}

test "syntax markdown: lists and quotes" {
    try expect(
        \\-[•]:one continued
        \\-[•]:two
        \\--[1.]:nested
        \\--[2.]:b
        \\-:more
        \\-[[x]]:done
        \\-[•]code c:int x;
        \\
    , "- one\n  continued\n- two\n  1. nested\n  2. b\n\n  more\n- [x] done\n- ```c\n  int x;\n  ```\n");
    try expect(
        \\>:quote one more c{x}
        \\>gap:
        \\>-[•]:in it
        \\>gap:
        \\>>:deeper
        \\
    , "> quote one\n> more `x`\n>\n> - in it\n>\n> > deeper\n");
}

test "syntax markdown: a paragraph's styles" {
    try expect(":Some s{bold }se{both}s{ x} and c{co de}, snake_case_x\n", "Some **bold *both* x** and `co de`, snake_case_x\n");
    try expect(":l{link}a{ (http://x.y)} l{img}a{ (a.png)} l{http://auto.link} [no][r] a[0]\n", "[link](http://x.y \"t\") ![img](a.png) <http://auto.link> [no][r] a[0]\n");
    try expect(":a*b & x{gone} c{a ` b}\n", "a\\*b &amp; ~~gone~~ ``a ` b``\n");
    try expect(":one\ntwo A &what;\n", "one  \ntwo &#65; &what;\n");
}

test "syntax markdown: text not all there yet" {
    try expect(":hello **bo\n", "hello **bo");
    try expect("code zig:const\n", "```zig\nconst");
    try expect("", "");
    try expect("-[•]:\n", "- ");
}
