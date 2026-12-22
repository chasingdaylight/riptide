//! Tests: a language server's log kept for its view as it comes, and
//! Restart Language Servers starting the server again, its log going on.

const std = @import("std");
const fake_project = @import("fake_project.zig");
const frame_test = @import("frame.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const waitFor = fake_project.waitFor;

fn logged(f: *Fixture) bool {
    const buf = &(f.frame.servers.logs.getPtr(.zig).buf orelse return false);
    return buf.len() != 0;
}

fn startedTwice(f: *Fixture) bool {
    return f.frame.servers.starts == 2 and fake_project.running(f);
}

fn loggedTwice(f: *Fixture) bool {
    const buf = &(f.frame.servers.logs.getPtr(.zig).buf orelse return false);
    var bytes: [4096]u8 = undefined;
    const n = buf.read(0, &bytes);
    return std.mem.count(u8, bytes[0..n], "fake server started") == 2;
}

test "ide server log: kept as it comes, and on after a restart" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    _ = try fake_project.open(&f, a, &tmp, "a.zig", "const a = 1;\n");
    try waitFor(&f, logged);
    try testing.expectEqual(@as(u64, 1), f.frame.servers.startOf(.zig));

    try f.frame.queue.push("restart_language_servers", .{});
    try f.step();
    try waitFor(&f, startedTwice);
    try waitFor(&f, loggedTwice);
    const buf = &(f.frame.servers.logs.getPtr(.zig).buf orelse return error.TestUnexpectedResult);
    const text = try buf.slice(a, .{ .min = 0, .max = buf.len() });
    try testing.expect(std.mem.find(u8, text, "---- started again ----") != null);
}
