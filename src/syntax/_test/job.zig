//! Tests: a parse on a thread of its own gives the tree of the text, edits
//! made while it runs included.

const std = @import("std");
const ts = @import("tree_sitter");
const text = @import("rstd").text;
const syntax = @import("../__root__.zig");

const testing = std.testing;
const Allocator = std.mem.Allocator;
const Buffer = text.Buffer;
const Syntax = syntax.Syntax;

/// A C source of `n` small functions.
fn source(arena: Allocator, n: usize) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (0..n) |i| try out.print(arena, "static int f{d}(int x) {{ return x * {d} + 1; }}\n", .{ i, i });
    return out.items;
}

/// The tree's S-expression, in `arena`.
fn treeText(arena: Allocator, s: *const Syntax) ![]const u8 {
    const tree = s.tree orelse return error.TestUnexpectedResult;
    const c = ts.ts_node_string(ts.ts_tree_root_node(tree));
    defer std.c.free(c);
    return arena.dupe(u8, std.mem.span(c));
}

/// The S-expression of `buf`'s text parsed here, whole.
fn fresh(arena: Allocator, buf: *const Buffer) ![]const u8 {
    var copy: Buffer = try .initText(testing.allocator, try buf.slice(arena, .{ .min = 0, .max = buf.len() }));
    defer copy.deinit();
    var s: Syntax = try .init(.c);
    defer s.deinit();
    try s.update(&copy);
    try testing.expect(!s.parsing());
    return treeText(arena, &s);
}

/// Updates until the parse running has been taken.
fn settle(s: *Syntax, buf: *Buffer) !void {
    var tries: usize = 0;
    while (s.parsing()) : (tries += 1) {
        if (tries > 20_000) return error.TestUnexpectedResult;
        try s.update(buf);
        if (s.parsing()) try std.Io.sleep(testing.io, .fromMilliseconds(1), .awake);
    }
}

test "syntax job: a text past the bound is parsed on a thread of its own" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var buf: Buffer = try .initText(testing.allocator, try source(a, 2000));
    defer buf.deinit();
    buf.track_changes = true;
    var s: Syntax = try .init(.c);
    defer s.deinit();
    s.async_min_bytes = 1000;
    try s.update(&buf);
    try testing.expect(s.parsing());
    // no tree until the parse is taken
    try testing.expect(s.tree == null);
    try settle(&s, &buf);
    try testing.expectEqual(@as(u64, 1), s.generation);
    try testing.expectEqualStrings(try fresh(a, &buf), try treeText(a, &s));
}

test "syntax job: edits made while it parses reach its tree" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var buf: Buffer = try .initText(testing.allocator, try source(a, 3000));
    defer buf.deinit();
    buf.track_changes = true;
    var s: Syntax = try .init(.c);
    defer s.deinit();
    s.async_min_bytes = 1000;
    try s.update(&buf);
    try settle(&s, &buf);

    // a first edit starts a parse; the others come while it runs
    try buf.replace(.{ .min = 0, .max = 0 }, "/* head */\n");
    try s.update(&buf);
    try testing.expect(s.parsing());
    const job = s.job orelse return error.TestUnexpectedResult;
    const len = buf.len();
    try buf.replace(.{ .min = len / 2, .max = len / 2 }, "int added(void) { return 2; }\n");
    try s.update(&buf);
    try buf.replace(.{ .min = 11, .max = 30 }, "");
    try s.update(&buf);
    try buf.replace(.{ .min = buf.len(), .max = buf.len() }, "void tail(void) {}\n");
    try s.update(&buf);
    // the edits are the job's to give its tree, unless it was taken meanwhile
    if (s.job == job) try testing.expectEqual(@as(usize, 3), job.since.items.len);
    try settle(&s, &buf);
    try testing.expectEqualStrings(try fresh(a, &buf), try treeText(a, &s));
}

test "syntax job: a small text is parsed at once, and deinit waits for a parse" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var buf: Buffer = try .initText(testing.allocator, try source(a, 3));
    defer buf.deinit();
    buf.track_changes = true;
    var s: Syntax = try .init(.c);
    try s.update(&buf);
    try testing.expect(!s.parsing());
    try testing.expect(s.tree != null);
    s.async_min_bytes = 0;
    try buf.replace(.{ .min = 0, .max = 0 }, "int g;\n");
    try s.update(&buf);
    try testing.expect(s.parsing());
    s.deinit();
}
