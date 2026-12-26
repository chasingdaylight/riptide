//! Tests: what the Memory view's search looks for (#872): the bytes of a
//! text, of hexadecimal digits and of an expression, and its commands.

const std = @import("std");
const eval = @import("../../../debug/eval/__root__.zig");
const made_up = @import("made_up_memory.zig");
const find_bar = @import("../memory/find_bar.zig");

const testing = std.testing;

test "ide debugger memory: the bytes a text, digits and an expression look for" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var mem: made_up.Memory = .{};
    @memcpy(mem.bytes[8..12], &[_]u8{ 1, 2, 3, 4 });
    var c: eval.Ctx = .init(testing.allocator);
    defer c.deinit();
    try mem.scope(&c, a);

    const cases = [_]struct { find_bar.Kind, []const u8, ?[]const u8 }{
        .{ .text, "a b", "a b" },
        .{ .text, "", null },
        .{ .utf16, "Hi", "H\x00i\x00" },
        .{ .utf16, "\xff", null },
        .{ .bytes, "48 65 6C", "Hel" },
        .{ .bytes, "48656c, 0x6c 7", "Hell\x07" },
        .{ .bytes, "486", null },
        .{ .bytes, "4g", null },
        .{ .value, "(uint32)0x1234", "\x34\x12\x00\x00" },
        .{ .value, "*(uint16 *)0x1009", "\x02\x03" },
        .{ .value, "no_such_name", null },
        .{ .value, "*(uint32 *)0x900000", null },
    };
    for (cases) |case| {
        errdefer std.debug.print("{t} \"{s}\"\n", .{ case[0], case[1] });
        switch (try find_bar.needleOf(&c, a, case[0], case[1])) {
            .bytes => |b| try testing.expectEqualSlices(u8, case[2] orelse return error.TestUnexpectedResult, b),
            .failed => |why| {
                errdefer std.debug.print("failed: {s}\n", .{why});
                try testing.expectEqual(null, case[2]);
            },
        }
    }
}

test "ide debugger memory: the search's commands open its row, choose a kind and go on" {
    var st: find_bar.State = .{};
    try testing.expect(!st.run("save"));
    // nothing to go on with yet
    try testing.expect(st.run("find_next"));
    try testing.expect(st.query.open and !st.go);
    // again while it is typed in: the next kind
    try testing.expect(st.run("search"));
    try testing.expect(st.query.open and st.kind == .utf16);
    st.query.edit.len = 3;
    @memcpy(st.query.input[0..3], "abc");
    st.query.keepNeedle();
    st.query.contents_focused = true;
    try testing.expect(st.run("find_prev"));
    try testing.expect(st.go and st.backward and st.kind == .utf16);
    // from the bytes, the row is typed in again
    try testing.expect(st.run("search"));
    try testing.expect(st.query.open and !st.query.contents_focused and !st.backward);
    try testing.expectEqualStrings("abc", st.query.text());
}
