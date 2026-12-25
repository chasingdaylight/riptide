//! Tests: what the frame keeps that points at the program's functions and
//! tables is what `Frame.bind` sets (#779): with every such address
//! spoiled, `bind` leaves none so, and the frame goes on.

const std = @import("std");
const sysinfo = @import("builtin");
const bench = @import("frame_bench.zig");
const frame_test = @import("frame.zig");
const Fake = @import("../agents/_test/fake_endpoint.zig");
const Frame = @import("../Frame.zig");
const Kept = @import("Kept.zig");
const terminal_view = @import("../terminal_view.zig");
const views = @import("../views.zig");

const testing = std.testing;

test "ide bind: sets every address of the program that the frame keeps" {
    if (sysinfo.target.os.tag != .windows) return error.SkipZigTest;
    var kept: Kept = .{ .child = testing.allocator };
    defer kept.deinit();
    const gpa = kept.allocator();
    var endpoint: Fake = .{ .gpa = testing.allocator };
    defer endpoint.deinit();
    var f: frame_test.Fixture = undefined;
    try f.initWith(gpa);
    defer f.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try bench.open(&f, .text, &tmp.sub_path);
    for ([_]bench.Scene{ .designer, .watch }) |scene| {
        try bench.setUp(&f, scene, &tmp.sub_path);
        try f.step();
    }
    for (&views.rules) |*r| {
        // a terminal's screen is the C library's, with functions in it (#783)
        if (r.build == &terminal_view.build) continue;
        try f.frame.queue.push(r.name, .{ .panel = f.frame.tree.focused.id });
        try f.step();
        try f.step();
    }
    // an agent's client, which has the tools too
    f.frame.mcp.starter = .{ .ctx = &endpoint, .start = Fake.start };
    try testing.expect(try f.frame.mcp.ensure(testing.io));
    try endpoint.message(1, "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}");
    try f.step();

    // git's processes, which use the frame's `Io` while they run, end first (#783)
    var tries: usize = 0;
    while (f.frame.git.query != null) : (tries += 1) {
        if (tries == 3000) return error.TestUnexpectedResult;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
        try f.step();
    }

    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    // what the window gives, and a constant of texts
    const mcp_endpoint = f.frame.mcp.endpoint orelse return error.TestUnexpectedResult;
    const known = [_]usize{ @intFromPtr(gpa.vtable), @intFromPtr(mcp_endpoint.vtable), @intFromPtr(&Fake.start), @intFromPtr(f.frame.symbols.value.path.ptr) };
    const found = try kept.scan(arena_state.allocator(), std.mem.asBytes(&f.frame), &known);
    // the rules, commands, bindings, availability and tools at least
    try testing.expect(found.len >= 8);
    Kept.spoil(found);
    f.frame.bind(testing.io);
    var left: usize = 0;
    for (found) |w| if (kept.isSpoiled(w)) {
        left += 1;
        report(&f.frame, &kept, w);
    };
    try testing.expectEqual(@as(usize, 0), left);
    for (0..3) |_| try f.step();
}

/// Says where `w` is and which function or table it was the address of.
fn report(frame: *const Frame, kept: *Kept, w: Kept.Found) void {
    std.debug.print("\nFrame.bind does not set the address of a {t}", .{w.kind});
    if (w.in) |start| {
        std.debug.print(", {d} bytes into what was allocated here:\n", .{w.at - start});
        std.debug.dumpStackTrace(&kept.trace(start));
    } else inline for (@typeInfo(Frame).@"struct".field_names) |name| {
        const at = @intFromPtr(&@field(frame, name));
        if (w.at >= at and w.at < at + @sizeOf(@FieldType(Frame, name))) std.debug.print(", {d} bytes into Frame.{s}\n", .{ w.at - at, name });
    }
    if (w.kind != .function) return;
    var address = [_]usize{w.value + 1};
    std.debug.print("the function:\n", .{});
    std.debug.dumpStackTrace(&.{ .return_addresses = &address, .skipped = .none });
}
