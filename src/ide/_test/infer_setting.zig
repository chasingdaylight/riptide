//! Tests: whether parameters are inferred, read from the user file, set in
//! User Settings and written back.

const std = @import("std");
const frame_test = @import("frame.zig");
const infer_setting = @import("../infer_setting.zig");

const testing = std.testing;

test "ide infer setting: read, written, and on by default" {
    const gpa = testing.allocator;
    try testing.expect(try infer_setting.read(gpa, ""));
    try testing.expect(try infer_setting.read(gpa, "infer_parameters: maybe\n"));
    for ([_]bool{ true, false }) |on| {
        const out = try infer_setting.write(gpa, on);
        defer gpa.free(out);
        try testing.expectEqual(on, out.len == 0);
        try testing.expectEqual(on, try infer_setting.read(gpa, out));
    }
}

test "ide infer setting: turned off in User Settings" {
    var f: frame_test.Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 1200, .y = 1100 };
    for (0..3) |_| try f.step();
    try f.frame.queue.push("edit_user_theme", .{});
    for (0..3) |_| try f.step();
    try testing.expect(f.frame.infer_parameters);
    try f.click(.left, "###infer_parameters");
    try testing.expect(!f.frame.infer_parameters);
    const out = try f.frame.userText(testing.allocator);
    defer testing.allocator.free(out);
    try testing.expect(!try infer_setting.read(testing.allocator, out));
}
