//! Through a debug adapter: what only some adapters have a request for, a
//! frame begun again (#869).

const std = @import("std");
const dap_test = @import("dap.zig");
const frame_test = @import("../../_test/frame.zig");
const leave_frame = @import("../leave_frame.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

fn atLine10(f: *Fixture) bool {
    return dap_test.stopped(f) and f.frame.debugger.stack.rows[0].place.line == 10;
}

fn refused(f: *Fixture) bool {
    return std.mem.eql(u8, f.frame.status, "The debugger: This frame cannot be restarted.");
}

test "ide debugger: through a debug adapter, Restart Frame is its request, and Return From Frame is refused" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    _ = try dap_test.projectOf(&f, &tmp, arena.allocator(), &.{""});
    try f.frame.queue.push("run", .{});
    try dap_test.stepUntil(&f, dap_test.stopped);
    try testing.expect(leave_frame.status(&f.frame, .restart_frame).enabled);
    try testing.expect(!leave_frame.status(&f.frame, .return_from_frame).enabled);
    try f.frame.queue.push("return_from_frame", .{});
    try f.step();
    try testing.expectEqualStrings("A debug adapter has no request to return from a frame", f.frame.status);
    try f.frame.queue.push("restart_frame", .{});
    try dap_test.stepUntil(&f, atLine10);
    f.frame.debugger.stack.selected = 1;
    try f.step();
    try f.frame.queue.push("restart_frame", .{});
    try dap_test.stepUntil(&f, refused);
    try f.frame.queue.push("kill_all", .{});
    try dap_test.stepUntil(&f, dap_test.ended);
}
