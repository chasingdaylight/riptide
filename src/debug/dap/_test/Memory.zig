//! Tests: the pages read through an adapter, over a page's end, the bytes
//! that changed at the next read, and those that could not be read.

const std = @import("std");
const Memory = @import("../Memory.zig");

const testing = std.testing;
const ps = Memory.page_size;

test "dap memory: pages asked for once, kept until they may have changed" {
    var m: Memory = .init(testing.allocator);
    defer m.deinit();
    m.can_read = true;
    var out: [4]u8 = undefined;
    var bad: [1]u64 = .{0};
    var changed: [1]u64 = .{0};

    // over the end of a page: both asked for, once
    var got = try m.read(ps - 2, &out, &bad, &changed);
    try testing.expect(got.stale and got.any_bad);
    try testing.expectEqual(0b1111, bad[0]);
    _ = try m.read(ps - 2, &out, null, null);
    try testing.expectEqual(2, m.wanted.items.len);
    const first = m.wanted.items[0];
    const second = m.wanted.items[1];
    m.wanted.clearRetainingCapacity();

    // the second page's first byte alone could be read
    const page: [ps]u8 = @splat(7);
    try m.answered(first, &page);
    try m.answered(second, &.{9});
    bad = .{0};
    got = try m.read(ps - 2, &out, &bad, &changed);
    try testing.expect(!got.stale and got.any_bad and !got.any_changed);
    try testing.expectEqualSlices(u8, &.{ 7, 7, 9, 0 }, &out);
    try testing.expectEqual(0b1000, bad[0]);
    try testing.expect(!m.waiting());

    // after a stop, what was had until it is read again, then what changed
    m.invalidate();
    got = try m.read(ps - 2, out[0..2], null, null);
    try testing.expect(got.stale and !got.any_bad);
    var next = page;
    next[ps - 1] = 8;
    try m.answered(m.wanted.items[0], &next);
    got = try m.read(ps - 2, out[0..2], null, &changed);
    try testing.expect(!got.stale and got.any_changed);
    try testing.expectEqual(0b10, changed[0]);

    // written only where the adapter writes
    try testing.expect(!try m.write(0x10, &.{1}));
    m.can_write = true;
    try testing.expect(try m.write(0x10, &.{1}));
    try testing.expect(m.waiting());
}
