//! Tests: a tool call's diff made once and kept, made again when its
//! texts change; a new file's diff all additions; the choices of its hunks
//! open again for another request (#525).

const std = @import("std");
const Diffs = @import("../Diffs.zig");

const testing = std.testing;

test "ide agents acp diffs: kept while the texts stay, made again when they change" {
    var d: Diffs = .init(testing.allocator);
    defer d.deinit();
    const first = try d.get("edit", 0, .{ .path = "a.txt", .old_text = "a\nb\n", .new_text = "a\nB\n" });
    try testing.expect(first.len != 0);
    const again = try d.get("edit", 0, .{ .path = "a.txt", .old_text = "a\nb\n", .new_text = "a\nB\n" });
    try testing.expectEqual(first.ptr, again.ptr);
    var removed: usize = 0;
    var added: usize = 0;
    for (again) |l| switch (l.kind) {
        .removed => removed += 1,
        .added => added += 1,
        else => {},
    };
    try testing.expectEqual(1, removed);
    try testing.expectEqual(1, added);
    // the hunks' choices, for one request
    const edit: @import("rstd").acp.types.Diff = .{ .path = "a.txt", .old_text = "a\nb\n", .new_text = "a\nB\n" };
    const h = try d.choices("edit", 0, edit, .{ .number = 1 });
    try testing.expectEqual(1, h.len);
    h[0] = .accepted;
    try testing.expectEqual(.accepted, (try d.choices("edit", 0, edit, .{ .number = 1 }))[0]);
    try testing.expectEqual(.accepted, (try d.choices("edit", 0, edit, null))[0]);
    try testing.expectEqual(.open, (try d.choices("edit", 0, edit, .{ .string = "2" }))[0]);
    // a new file
    const new = try d.get("edit", 0, .{ .path = "a.txt", .old_text = null, .new_text = "x\ny\n" });
    added = 0;
    for (new) |l| added += @intFromBool(l.kind == .added);
    try testing.expectEqual(2, added);
    try testing.expectEqual(1, d.list.items.len);
    _ = try d.get("other", 0, .{ .path = "b.txt", .old_text = "", .new_text = "z\n" });
    try testing.expectEqual(2, d.list.items.len);
}
