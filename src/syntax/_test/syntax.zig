const std = @import("std");
const text = @import("rstd").text;
const syntax = @import("../__root__.zig");

const testing = std.testing;
const Buffer = text.Buffer;
const Syntax = syntax.Syntax;

/// The capture names over `needle`'s first match in `buf`.
fn namesAt(arena: std.mem.Allocator, s: *const Syntax, buf: *const Buffer, q: *const syntax.Query, needle: []const u8) ![]const []const u8 {
    const all = try buf.slice(arena, .{ .min = 0, .max = buf.len() });
    const at = std.mem.find(u8, all, needle) orelse return error.TestUnexpectedResult;
    const caps = try s.captures(arena, buf, q, .{ .min = 0, .max = buf.len() });
    var out: std.ArrayList([]const u8) = .empty;
    for (caps) |c| if (c.range.min == at and c.range.max == at + needle.len) try out.append(arena, q.captureName(c.id));
    return out.items;
}

fn has(names: []const []const u8, name: []const u8) bool {
    for (names) |n| if (std.mem.eql(u8, n, name)) return true;
    return false;
}

test "syntax: the languages' queries compile, and C has highlights only" {
    var qs: syntax.Queries = .init(testing.allocator);
    defer qs.deinit();
    try testing.expect(try qs.get(.c, .highlights) != null);
    try testing.expect(try qs.get(.c, .folds) == null);
    try testing.expect(try qs.get(.c, .indents) == null);
    try testing.expect(try qs.get(.zig, .highlights) != null);
    try testing.expect(try qs.get(.zig, .folds) != null);
    try testing.expect(try qs.get(.zig, .indents) != null);
    try testing.expectEqual(syntax.Language.c, syntax.Language.fromPath("a/b.H").?);
    try testing.expectEqual(syntax.Language.zig, syntax.Language.fromPath("build.zig.zon").?);
    try testing.expect(syntax.Language.fromPath("readme.md") == null);
}

test "syntax: highlights with their predicates, parsed again after edits" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var qs: syntax.Queries = .init(testing.allocator);
    defer qs.deinit();
    const q = (try qs.get(.c, .highlights)) orelse return error.TestUnexpectedResult;
    var buf: Buffer = try .initText(testing.allocator, "#define MAX_LEN 4\nint f(void) { return MAX_LEN; } // done\n");
    defer buf.deinit();
    buf.track_changes = true;
    var s: Syntax = try .init(.c);
    defer s.deinit();
    try s.update(&buf);
    try testing.expect(has(try namesAt(a, &s, &buf, q, "return"), "keyword"));
    try testing.expect(has(try namesAt(a, &s, &buf, q, "// done"), "comment"));
    // `#match?` takes the upper case name as a constant
    try testing.expect(has(try namesAt(a, &s, &buf, q, "MAX_LEN"), "constant"));
    try testing.expect(!has(try namesAt(a, &s, &buf, q, "f"), "constant"));

    // an edit: the tree follows it
    try buf.replace(.{ .min = 0, .max = 0 }, "/* head */\n");
    try testing.expect(buf.changes.items.len != 0);
    try s.update(&buf);
    try testing.expectEqual(@as(usize, 0), buf.changes.items.len);
    try testing.expect(has(try namesAt(a, &s, &buf, q, "/* head */"), "comment"));
    try testing.expect(has(try namesAt(a, &s, &buf, q, "return"), "keyword"));
    _ = try buf.undo();
    try s.update(&buf);
    try testing.expect((try namesAt(a, &s, &buf, q, "#define")).len != 0);
}

test "syntax: Zig's folds and indentation" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var qs: syntax.Queries = .init(testing.allocator);
    defer qs.deinit();
    const src = "pub fn main() void {\n    if (true) {\n        f();\n    }\n}\n";
    var buf: Buffer = try .initText(testing.allocator, src);
    defer buf.deinit();
    var s: Syntax = try .init(.zig);
    defer s.deinit();
    try s.update(&buf);
    const fq = (try qs.get(.zig, .folds)) orelse return error.TestUnexpectedResult;
    const folds = try s.folds(a, &buf, fq);
    try testing.expectEqual(@as(usize, 2), folds.len);
    try testing.expectEqual(Syntax.Fold{ .row = 0, .last = 4 }, folds[0]);
    try testing.expectEqual(Syntax.Fold{ .row = 1, .last = 3 }, folds[1]);
    const iq = (try qs.get(.zig, .indents)) orelse return error.TestUnexpectedResult;
    // after `if (true) {`, one level more than the `if`
    const after_brace = std.mem.find(u8, src, "{\n        f") orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("        ", (try s.indentAt(a, &buf, iq, after_brace + 1, "    ")) orelse return error.TestUnexpectedResult);
    try testing.expect(try s.indentAt(a, &buf, iq, 0, "    ") == null);
}
