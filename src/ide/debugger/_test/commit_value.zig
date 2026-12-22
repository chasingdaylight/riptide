//! Tests: a value cell's text written where its evaluation is, in a
//! made-up process's memory (#351).
// cspell:ignore irtree

const std = @import("std");
const eval = @import("../../../debug/eval/__root__.zig");
const commit_value = @import("../commit_value.zig");
const made_up = @import("made_up_memory.zig");

const testing = std.testing;
const core = eval.core;

const base = made_up.base;

test "ide debugger: a value's text is written as its type's, as text, and as an address" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var mem: made_up.Memory = .{};
    var c: eval.Ctx = .init(testing.allocator);
    defer c.deinit();
    try mem.scope(&c, a);

    // a number, as an expression of its type
    const n = try eval.bundles.evalFromString(&c, "*((int32 *)0x1000)");
    try testing.expectEqual(core.Mode.offset, n.irtree.mode);
    try testing.expect(try commit_value.commit(&c, a, n, "40 + 2"));
    try testing.expectEqual(@as(i32, 42), std.mem.readInt(i32, mem.bytes[0..4], .little));
    try testing.expect(try commit_value.commit(&c, a, n, "-7"));
    try testing.expectEqual(@as(i32, -7), std.mem.readInt(i32, mem.bytes[0..4], .little));
    // only its own bytes
    try testing.expectEqual(@as(u8, 0), mem.bytes[4]);
    // what does not evaluate writes nothing
    const writes = mem.writes;
    try testing.expect(!try commit_value.commit(&c, a, n, "nothing_here"));
    try testing.expectEqual(writes, mem.writes);

    // a pointer to characters given text in quotes: the text where it points
    // (`char8 **` reads as `char8 *`, as in the reference)
    std.mem.writeInt(u64, mem.bytes[8..16], base + 0x20, .little);
    const p = try eval.bundles.evalFromString(&c, "*(((char8 *) *)0x1008)");
    try testing.expect(try commit_value.commit(&c, a, p, "\"hi\\n\""));
    try testing.expectEqualSlices(u8, "hi\n\x00", mem.bytes[0x20..0x24]);
    try testing.expectEqual(base + 0x20, std.mem.readInt(u64, mem.bytes[8..16], .little));
    // and without quotes, an address
    try testing.expect(try commit_value.commit(&c, a, p, "0x1030"));
    try testing.expectEqual(@as(u64, 0x1030), std.mem.readInt(u64, mem.bytes[8..16], .little));

    // a value that is not a place is not written
    const v = try eval.bundles.evalFromString(&c, "1 + 2");
    try testing.expect(!try commit_value.commit(&c, a, v, "5"));
}
