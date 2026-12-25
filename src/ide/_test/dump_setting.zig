//! Tests: whether a crash dump has all the memory, read from the user file,
//! set in User Settings and written back.

const std = @import("std");
const dump_setting = @import("../dump_setting.zig");
const frame_test = @import("frame.zig");

const testing = std.testing;

test "ide dump setting: read, written, and off by default" {
    const gpa = testing.allocator;
    try testing.expect(!try dump_setting.read(gpa, ""));
    for ([_]bool{ true, false }) |on| {
        const out = try dump_setting.write(gpa, on);
        defer gpa.free(out);
        try testing.expectEqual(!on, out.len == 0);
        try testing.expectEqual(on, try dump_setting.read(gpa, out));
    }
}

test "ide dump setting: turned on in User Settings" {
    var f: frame_test.Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 1200, .y = 1200 };
    for (0..3) |_| try f.step();
    try f.frame.queue.push("edit_user_theme", .{});
    for (0..3) |_| try f.step();
    try testing.expect(!f.frame.full_memory_crash_dumps);
    try f.click(.left, "###full_memory_crash_dumps");
    try testing.expect(f.frame.full_memory_crash_dumps);
    const out = try f.frame.userText(testing.allocator);
    defer testing.allocator.free(out);
    try testing.expect(try dump_setting.read(testing.allocator, out));
}
