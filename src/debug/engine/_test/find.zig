//! Tests: bytes looked for in a made-up program's memory (#872): forward
//! and backward, round the end, over reads that fail, and canceled.

const std = @import("std");
const find = @import("../find.zig");
const demon = @import("rstd").demon;

const testing = std.testing;
const Range = demon.Range;

/// Memory in pieces, of which the pages in `bad` cannot be read after all.
const Pieces = struct {
    ranges: []const Range,
    /// All of it, from address 0 on.
    bytes: []u8,
    bad: Range = .{},
    progress: find.Progress = .{},

    fn next(ctx: *anyopaque, vaddr: u64) ?Range {
        const self: *Pieces = @ptrCast(@alignCast(ctx));
        for (self.ranges) |r| if (r.max > vaddr) return .{ .min = @max(r.min, vaddr), .max = r.max };
        return null;
    }

    /// Nothing where a part cannot be read, as a program's memory.
    fn read(ctx: *anyopaque, vaddr: u64, dst: []u8) u64 {
        const self: *Pieces = @ptrCast(@alignCast(ctx));
        const end = vaddr + dst.len;
        if (vaddr < self.bad.max and end > self.bad.min) return 0;
        @memcpy(dst, self.bytes[@intCast(vaddr)..@intCast(end)]);
        return dst.len;
    }

    fn put(self: *Pieces, vaddr: usize, text: []const u8) void {
        @memcpy(self.bytes[vaddr..][0..text.len], text);
    }

    fn expect(self: *Pieces, want: ?find.Found, p: find.Params) !void {
        const m: find.Memory = .{ .ctx = self, .next = next, .read = read };
        try testing.expectEqual(want, try find.find(testing.allocator, m, p, &self.progress));
    }
};

test "engine: bytes found in memory, forward and backward, round its end" {
    const bytes = try testing.allocator.alloc(u8, 4 << 20);
    defer testing.allocator.free(bytes);
    @memset(bytes, 0);
    var m: Pieces = .{ .bytes = bytes, .ranges = &.{
        .{ .min = 0x1000, .max = 0x3000 },
        .{ .min = 0x3000, .max = 0x5000 },
        .{ .min = 0x10000, .max = 0x300000 },
    } };
    const all: Range = .{ .min = 0, .max = 0x400000 };
    // over two ranges that touch, over two chunks, and one in no range
    m.put(0x2ffe, "abcd");
    m.put(0x10ffff, "abcd");
    m.put(0x8000, "abcd");
    try m.expect(.{ .vaddr = 0x2ffe, .wrapped = false }, .{ .needle = "abcd", .within = all, .from = 0 });
    try m.expect(.{ .vaddr = 0x2ffe, .wrapped = false }, .{ .needle = "abcd", .within = all, .from = 0x2ffe });
    try m.expect(.{ .vaddr = 0x10ffff, .wrapped = false }, .{ .needle = "abcd", .within = all, .from = 0x2fff });
    try m.expect(.{ .vaddr = 0x2ffe, .wrapped = true }, .{ .needle = "abcd", .within = all, .from = 0x110000 });
    try m.expect(.{ .vaddr = 0x2ffe, .wrapped = false }, .{ .needle = "abcd", .within = all, .from = 0x10ffff, .backward = true });
    try m.expect(.{ .vaddr = 0x10ffff, .wrapped = true }, .{ .needle = "abcd", .within = all, .from = 0x2ffe, .backward = true });
    try m.expect(null, .{ .needle = "abca", .within = all, .from = 0 });
    try m.expect(null, .{ .needle = "", .within = all, .from = 0 });
    // the whole match lies in the range asked for
    try m.expect(null, .{ .needle = "abcd", .within = .{ .min = 0x1000, .max = 0x3001 }, .from = 0 });
    try m.expect(.{ .vaddr = 0x2ffe, .wrapped = false }, .{ .needle = "abcd", .within = .{ .min = 0x2ffe, .max = 0x3002 }, .from = 0 });

    m.progress.cancel.store(true, .monotonic);
    try m.expect(null, .{ .needle = "abcd", .within = all, .from = 0 });
}

test "engine: a page that cannot be read hides only what lies on it" {
    var bytes: [0x5000]u8 = @splat(0);
    var m: Pieces = .{ .bytes = &bytes, .ranges = &.{.{ .min = 0x1000, .max = 0x5000 }}, .bad = .{ .min = 0x2000, .max = 0x3000 } };
    const all: Range = .{ .min = 0, .max = 0x5000 };
    m.put(0x1ffc, "abcd");
    m.put(0x2100, "abcd");
    m.put(0x3ffe, "abcd");
    try m.expect(.{ .vaddr = 0x1ffc, .wrapped = false }, .{ .needle = "abcd", .within = all, .from = 0 });
    try m.expect(.{ .vaddr = 0x3ffe, .wrapped = false }, .{ .needle = "abcd", .within = all, .from = 0x1ffd });
    try m.expect(.{ .vaddr = 0x1ffc, .wrapped = false }, .{ .needle = "abcd", .within = all, .from = 0x3ffe, .backward = true });
    try m.expect(.{ .vaddr = 0x3ffe, .wrapped = true }, .{ .needle = "abcd", .within = all, .from = 0x1ffc, .backward = true });
}
