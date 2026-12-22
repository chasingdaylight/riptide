//! Tests: RIPTIDE's own folds query for C, on a source with each kind of
//! fold it gives.

const std = @import("std");
const text = @import("rstd").text;
const syntax = @import("../__root__.zig");

const testing = std.testing;
const Buffer = text.Buffer;
const Fold = syntax.Syntax.Fold;

const source =
    \\/* A comment
    \\   of two lines. */
    \\#include <stdio.h>
    \\#define TWICE(x) \
    \\    ((x) * 2)
    \\struct point {
    \\    int x;
    \\    int y;
    \\};
    \\enum color {
    \\    RED,
    \\    GREEN,
    \\};
    \\static const int table[] = {
    \\    1,
    \\    2,
    \\};
    \\#ifdef DEBUG
    \\int debug = 1;
    \\#else
    \\int debug = 0;
    \\#endif
    \\int add(int a,
    \\        int b) {
    \\    switch (a) {
    \\    case 1:
    \\        return b;
    \\    default:
    \\        return a + b;
    \\    }
    \\}
    \\
;

test "syntax: C's folds: comments, macros, bodies, initializers, #if blocks, parameters and cases" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var qs: syntax.Queries = .init(testing.allocator);
    defer qs.deinit();
    var buf: Buffer = try .initText(testing.allocator, source);
    defer buf.deinit();
    var s: syntax.Syntax = try .init(.c);
    defer s.deinit();
    try s.update(&buf);
    const q = (try qs.get(.c, .folds)) orelse return error.TestUnexpectedResult;
    const folds = try s.folds(arena.allocator(), &buf, q);
    const expected = [_]Fold{
        .{ .row = 0, .last = 1 }, // the comment
        .{ .row = 3, .last = 4 }, // the macro
        .{ .row = 5, .last = 8 }, // the struct's body
        .{ .row = 9, .last = 12 }, // the enum's
        .{ .row = 13, .last = 16 }, // the initializer
        .{ .row = 17, .last = 21 }, // the #ifdef block
        .{ .row = 19, .last = 20 }, // its #else
        .{ .row = 22, .last = 23 }, // the parameters
        .{ .row = 23, .last = 30 }, // the function's body
        .{ .row = 24, .last = 29 }, // the switch's
        .{ .row = 25, .last = 26 }, // a case
        .{ .row = 27, .last = 28 }, // the default
    };
    try testing.expectEqualSlices(Fold, &expected, folds);
}

test "syntax: a C file of one line has no folds" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var qs: syntax.Queries = .init(testing.allocator);
    defer qs.deinit();
    var buf: Buffer = try .initText(testing.allocator, "int main(void) { return 0; } /* done */\n");
    defer buf.deinit();
    var s: syntax.Syntax = try .init(.c);
    defer s.deinit();
    try s.update(&buf);
    const q = (try qs.get(.c, .folds)) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(@as(usize, 0), (try s.folds(arena.allocator(), &buf, q)).len);
}
