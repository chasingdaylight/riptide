//! Tests: keys and their `##` and `###` rules, scroll points, the event
//! list.

const std = @import("std");
const core = @import("../__root__.zig");

const testing = std.testing;
const Key = core.Key;

test "core: a key hashes its string from the seed" {
    const seed = Key.fromString(.zero, "parent");
    const a = Key.fromString(seed, "child");
    try testing.expect(!a.isZero());
    try testing.expect(a.eql(Key.fromString(seed, "child")));
    try testing.expect(!a.eql(Key.fromString(.zero, "child")));
    try testing.expect(!a.eql(Key.fromString(seed, "other")));
    try testing.expect(Key.fromString(seed, "").isZero());
    try testing.expectEqual(std.hash.XxHash3.hash(seed.v, "child"), a.v);
}

test "core: ## hides the rest of a key string, ### keys by it alone" {
    try testing.expectEqualStrings("Save", core.displayPart("Save##file_menu"));
    try testing.expectEqualStrings("Save", core.displayPart("Save###save"));
    try testing.expectEqualStrings("plain", core.displayPart("plain"));
    try testing.expectEqualStrings("###save", core.hashPart("Save###save"));
    try testing.expectEqualStrings("Save##file_menu", core.hashPart("Save##file_menu"));

    // ## keeps the whole string in the hash: same label, different keys
    try testing.expect(!Key.fromString(.zero, "OK##a").eql(Key.fromString(.zero, "OK##b")));
    // ###: different labels, same key
    try testing.expect(Key.fromString(.zero, "Open (3)###open").eql(Key.fromString(.zero, "Open (4)###open")));
    try testing.expect(Key.fromString(.zero, "x###open").eql(Key.fromString(.zero, "###open")));

    var buf: [64]u8 = undefined;
    var fba: std.heap.FixedBufferAllocator = .init(&buf);
    const k = try Key.fromPrint(fba.allocator(), .zero, "row_{d}", .{7});
    try testing.expect(k.eql(Key.fromString(.zero, "row_7")));
}

test "core: a scroll point moves its index and keeps its place" {
    var pt: core.ScrollPt = .make(10, 2.5);
    pt.targetIdx(11);
    try testing.expectEqual(@as(i64, 11), pt.idx);
    try testing.expectEqual(@as(f32, 1.5), pt.off);
    pt.clampIdx(.{ .min = 0, .max = 20 });
    try testing.expectEqual(@as(i64, 11), pt.idx);
    pt.clampIdx(.{ .min = 15, .max = 20 });
    try testing.expectEqual(@as(i64, 15), pt.idx);
    try testing.expectEqual(@as(f32, -2.5), pt.off);
}

test "core: sizes" {
    const s = core.Size.px(20, 1);
    try testing.expectEqual(core.SizeKind.pixels, s.kind);
    try testing.expectEqual(@as(f32, 30), core.Size.em(2, 15, 1).value);
    try testing.expectEqual(core.SizeKind.children_sum, core.Size.childrenSum(1).kind);
}

test "core: eaten events are skipped" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var list: core.EventList = .empty;
    _ = try list.push(arena, .{ .kind = .text, .string = "a" });
    _ = try list.push(arena, .{ .kind = .text, .string = "b" });
    _ = try list.push(arena, .{ .kind = .text, .string = "c" });
    // pushing moves the nodes: take pointers after
    const b = list.next(list.next(null)).?;
    list.eat(b);
    list.eat(b);
    try testing.expectEqual(@as(usize, 2), list.count);
    const first = list.next(null).?;
    try testing.expectEqualStrings("a", first.v.string);
    try testing.expectEqualStrings("c", list.next(first).?.v.string);
    try testing.expectEqual(@as(?*core.EventNode, null), list.next(list.next(first)));
}
