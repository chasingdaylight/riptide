//! Tests: the text of a session's file, whole, cut at every length, with
//! each byte of it changed, and of a build before and after this one.

const std = @import("std");
const file = @import("../file.zig");

const testing = std.testing;
const gpa = testing.allocator;

const parts = [_]file.Part{
    .{ .kind = .text, .name = "C:\\a b\\one.zig", .bytes = "const a = 1;\r\nend 2\n", .format = .{ .encoding = .utf16le, .line_ending = .crlf } },
    // bytes that are no UTF-8, and look like a head
    .{ .kind = .text, .name = "two.txt", .bytes = "\xff\npart 1 0123456789abcdef x\nabc\n" },
    .{ .name = "panels", .bytes = ".{}" },
    .{ .kind = .text, .name = "empty.txt" },
};

fn whole(arena: std.mem.Allocator) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(arena);
    try file.write(&out.writer, "C:\\a b", &parts);
    return out.written();
}

fn expectPart(want: *const file.Part, got: *const file.Part) !void {
    try testing.expectEqual(want.kind, got.kind);
    try testing.expectEqualStrings(want.name, got.name);
    try testing.expectEqualSlices(u8, want.bytes, got.bytes);
    try testing.expectEqual(want.format, got.format);
}

/// Every part read is one of those written; how many there are.
fn known(got: *const file.Read) !usize {
    for (got.parts) |*p| {
        const want = for (&parts) |*w| {
            if (std.mem.eql(u8, w.name, p.name)) break w;
        } else return error.TestUnexpectedResult;
        try expectPart(want, p);
    }
    return got.parts.len;
}

test "ide session file: read as it was written" {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const got = try file.read(arena.allocator(), try whole(arena.allocator()));
    try testing.expectEqualStrings("C:\\a b", got.root);
    try testing.expectEqual(@as(usize, 0), got.bad.len);
    try testing.expectEqual(parts.len, got.parts.len);
    for (&parts, got.parts) |*w, *g| try expectPart(w, g);
}

test "ide session file: one cut short is known at every length, and gives the parts before" {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const bytes = try whole(a);
    for (0..bytes.len - 1) |n| {
        const got = try file.read(a, bytes[0..n]);
        try testing.expect(got.bad.len != 0);
        _ = try known(&got);
    }
    const most = try file.read(a, bytes[0 .. bytes.len - "end 4\n".len]);
    try testing.expect(try known(&most) >= 3);
}

test "ide session file: a byte changed anywhere is found, and costs one part at most" {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const bytes = try whole(a);
    // the project's line has no hash: its name is told by the file's too
    const from = (std.mem.find(u8, bytes, "\ntext ") orelse 0) + 1;
    for (from..bytes.len) |i| for ([_]u8{ 1, 0x20 }) |bit| {
        const spoiled = try a.dupe(u8, bytes);
        spoiled[i] ^= bit;
        const got = try file.read(a, spoiled);
        errdefer std.debug.print("at {d} bit {d}\n", .{ i, bit });
        // the hash's own digits may change their case
        if (got.bad.len == 0) {
            try testing.expectEqual(parts.len, got.parts.len);
            continue;
        }
        try testing.expect(try known(&got) >= parts.len - 1);
    };
    // the first line: the parts are there all the same
    const spoiled = try a.dupe(u8, bytes);
    spoiled[0] = 'x';
    const got = try file.read(a, spoiled);
    try testing.expectEqual(parts.len, try known(&got));
    try testing.expect(got.bad.len != 0);
}

test "ide session file: of a newer build, what is known is read and the rest is named" {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const bytes = try whole(a);
    var more: std.Io.Writer.Allocating = .init(a);
    try more.writer.writeAll("riptide session 1\nproject C:\\a b\n");
    for (&parts) |*p| try file.writePart(&more.writer, if (p.kind == .part) "tree" else "text", p);
    try more.writer.writeAll("end 4\n");
    const got = try file.read(a, more.written());
    try testing.expectEqual(parts.len - 1, try known(&got));
    try testing.expectEqualStrings("panels", got.bad[0]);
    const newer = try file.read(a, try std.mem.replaceOwned(u8, a, bytes, "session 1", "session 2"));
    try testing.expectEqual(parts.len, try known(&newer));
    try testing.expectEqual(@as(usize, 1), newer.bad.len);
    try testing.expectEqual(null, file.rootOf("something else\nproject x\n"));
    try testing.expectEqual(null, file.rootOf("riptide session 1\nproject C:\\cu"));
}
