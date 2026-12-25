//! The value hover's tokens and expression ranges, without a window.

const std = @import("std");
const tokens = @import("../hover/tokens.zig");
const expr_range = @import("../hover/expr_range.zig");

const testing = std.testing;

fn kinds(a: std.mem.Allocator, lang: tokens.Lang, line: []const u8) ![]const tokens.Kind {
    const list = try tokens.fromLine(a, lang, line);
    const out = try a.alloc(tokens.Kind, list.len);
    for (list, out) |t, *k| k.* = t.kind;
    return out;
}

test "ide debugger hover: a line of C splits into the reference's tokens" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const line = "    int v = p->a[i] + 0x1f; // done";
    const list = try tokens.fromLine(a, .c, line);
    var texts: std.ArrayList([]const u8) = .empty;
    for (list) |t| if (t.kind != .whitespace) try texts.append(a, line[t.min..t.max]);
    const want = [_][]const u8{ "int", "v", "=", "p", "->", "a", "[", "i", "]", "+", "0x1f", ";", "// done" };
    try testing.expectEqual(want.len, texts.items.len);
    for (want, texts.items) |w, got| try testing.expectEqualStrings(w, got);
    try testing.expectEqual(tokens.Kind.keyword, list[1].kind);
    try testing.expectEqual(tokens.Kind.line_comment, list[list.len - 1].kind);
}

test "ide debugger hover: C's strings, and its preprocessor lines split by their strings" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqualSlices(tokens.Kind, &.{ .identifier, .symbol, .string, .symbol, .symbol }, try kinds(a, .c, "f(\"a b\");"));
    try testing.expectEqualSlices(tokens.Kind, &.{ .meta, .string }, try kinds(a, .c, "#include <stdio.h>"));
}

test "ide debugger hover: Zig's keywords are its own, and a line of no language has no tokens" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqualSlices(tokens.Kind, &.{ .keyword, .whitespace, .identifier }, try kinds(a, .zig, "const x"));
    try testing.expectEqualSlices(tokens.Kind, &.{ .identifier, .whitespace, .identifier }, try kinds(a, .c, "const_ x"));
    try testing.expectEqual(0, (try tokens.fromLine(a, .none, "int x;")).len);
}

fn at(a: std.mem.Allocator, line: []const u8, needle: []const u8) ![]const u8 {
    const off = std.mem.find(u8, line, needle) orelse return error.TestUnexpectedResult;
    return expr_range.textAt(a, .c, line, off);
}

test "ide debugger hover: the expression at an offset takes its member chain and subscripts" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const line = "    total += s.items[i].count * deb_counter;";
    try testing.expectEqualStrings("total", try at(a, line, "tal"));
    try testing.expectEqualStrings("s", try at(a, line, "s."));
    try testing.expectEqualStrings("s.items", try at(a, line, "items"));
    try testing.expectEqualStrings("s.items[i]", try at(a, line, "]"));
    try testing.expectEqualStrings("s.items[i].count", try at(a, line, "count"));
    try testing.expectEqualStrings("deb_counter", try at(a, line, "deb_"));
    try testing.expectEqualStrings("p->next", try at(a, "x = p->next;", "next"));
}

test "ide debugger hover: a number alone, a symbol or a space is no expression" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const line = "    x = 42 + y;";
    try testing.expectEqualStrings("", try at(a, line, "42"));
    try testing.expectEqualStrings("", try at(a, line, "+"));
    try testing.expectEqualStrings("", try expr_range.textAt(a, .c, line, 0));
    try testing.expectEqualStrings("", try expr_range.textAt(a, .c, line, line.len));
    try testing.expectEqualStrings("", try at(a, "f(\"abc\");", "abc"));
}

test "ide debugger hover: a line of disassembly splits as the reference's, a register its own expression" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const line = "mov rax, qword ptr [rsp+0x8] > main.c:3";
    const list = try tokens.fromLine(a, .disasm_x64_intel, line);
    var texts: std.ArrayList([]const u8) = .empty;
    for (list) |t| if (t.kind != .whitespace) try texts.append(a, line[t.min..t.max]);
    const want = [_][]const u8{ "mov", "rax", ",", "qword", "ptr", "[", "rsp", "+", "0x8", "]", "> main.c:3" };
    try testing.expectEqual(want.len, texts.items.len);
    for (want, texts.items) |w, got| try testing.expectEqualStrings(w, got);
    try testing.expectEqual(tokens.Kind.keyword, list[2].kind);
    try testing.expectEqual(tokens.Kind.line_comment, list[list.len - 1].kind);
    const off = std.mem.find(u8, line, "rax") orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("rax", try expr_range.textAt(a, .disasm_x64_intel, line, off + 1));
    // a name in parentheses is an identifier
    const call = try tokens.fromLine(a, .disasm_x64_intel, "call 0x1000 (deb_inner)");
    try testing.expectEqual(tokens.Kind.identifier, call[call.len - 2].kind);
}
