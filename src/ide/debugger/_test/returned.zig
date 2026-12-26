//! What a function returned, after Step Out, through the window's frame on
//! the engine's test programs (#866).

const std = @import("std");
const build_options = @import("build_options");
const engine = @import("../../../debug/engine/__root__.zig");
const agent_call = @import("../../agents/_test/call.zig");
const frame_test = @import("../../_test/frame.zig");
const Session = @import("Session.zig");
const watch_rows = @import("../watch/text_rows.zig");

const testing = std.testing;
const name = "$returned";

/// The stop the frame waits for comes after this message.
var after_msg: engine.MsgId = 0;

fn stepped(f: *frame_test.Fixture) bool {
    const d = &f.frame.debugger;
    const ls = d.last_stop orelse return false;
    return !d.running and ls.msg_id > after_msg and d.stack.done and d.stopped != null;
}

fn send(s: *Session, command: []const u8) !void {
    after_msg = s.f.frame.debugger.next_msg_id - 1;
    try s.f.frame.queue.push(command, .{});
    try s.stepUntil(stepped);
}

/// A function's value: `text` in it, or none.
const Want = struct { text: ?[]const u8, exact: bool = true };

/// From a stop in `stop`, out of it and of the function that called it,
/// then to the next.
fn expectReturned(s: *Session, want: Want) !void {
    try send(s, "step_out");
    // `stop` returns nothing
    var found = try s.rows(0, "locals", &.{}, &.{});
    try testing.expectEqual(null, watch_rows.find(found, name));
    try send(s, "step_out");
    const text = want.text orelse {
        found = try s.rows(0, "locals", &.{}, &.{});
        return testing.expectEqual(null, watch_rows.find(found, name));
    };
    if (want.exact) {
        found = try s.rows(0, "locals", &.{}, &.{.{ name, text }});
        return testing.expectEqualStrings(text, try Session.valueOf(found, name));
    }
    // memory not yet read reads as zeros
    var value: []const u8 = "";
    for (0..50) |_| {
        value = try Session.valueOf(try s.rows(0, "locals", &.{}, &.{}), name);
        if (std.mem.find(u8, value, text) != null) return;
        try std.Io.sleep(testing.io, .fromMilliseconds(20), .awake);
    }
    return testing.expectEqualStrings(text, value);
}

const Program = @import("../../../debug/engine/_test/harness.zig").Program;

fn expectAll(program: Program, wants: []const Want) !void {
    var s: Session = undefined;
    try s.init(program, "stop");
    defer s.deinit();
    for (wants, 0..) |w, i| {
        if (i != 0) try send(&s, "run");
        expectReturned(&s, w) catch |err| {
            std.debug.print("{s}: function {d}\n", .{ program.exe, i });
            return err;
        };
    }
    try s.kill();
}

const c_src = build_options.returned_src;
const wide = [_]Want{
    .{ .text = "42" },
    .{ .text = "-5000000000" },
    .{ .text = "2.5" },
    .{ .text = "0.25" },
    .{ .text = "\"read\"", .exact = false },
    .{ .text = "1" },
    .{ .text = "RT_GREEN", .exact = false },
    .{ .text = "{3, 4, 0.5}" },
    .{ .text = "{3, 4}" },
    .{ .text = "9" },
    // no caller uses it, so that an optimizer need not leave it
    .{ .text = null },
    // the innermost of three
    .{ .text = "1" },
};

/// `of` where a small structure is not shown and a `bool` reads as `flag`.
fn changed(of: [wide.len]Want, flag: []const u8, has_small: bool) [wide.len]Want {
    var out = of;
    out[5].text = flag;
    if (!has_small) out[8].text = null;
    return out;
}

test "ide debugger: what a C function returned is a row of Locals after Step Out" {
    try expectAll(.{ .exe = build_options.returned_exe, .src = c_src }, &wide);
    try expectAll(.{ .exe = build_options.returned_dwarf_exe, .src = c_src }, &changed(wide, "true", true));
}

test "ide debugger: what a 32-bit C function returned" {
    try expectAll(.{ .exe = build_options.returned_x86_exe, .src = c_src }, &changed(wide, "1", false));
    try expectAll(.{ .exe = build_options.returned_x86_dwarf_exe, .src = c_src }, &changed(wide, "true", false));
}

test "ide debugger: what an optimized C function returned" {
    var wants = wide;
    // its caller was given the value by the optimizer
    wants[9].text = null;
    try expectAll(.{ .exe = build_options.returned_fast_exe, .src = c_src }, &wants);
    try expectAll(.{ .exe = build_options.returned_x86_fast_exe, .src = c_src }, &changed(wants, "1", false));
}

test "ide debugger: what functions of C++ and Zig returned" {
    try expectAll(.{ .exe = build_options.returned_cpp_exe, .src = build_options.returned_cpp_src }, &.{
        .{ .text = "16" },
        .{ .text = "4", .exact = false },
        .{ .text = "{4, 5, 6}" },
        // a small structure is returned in one of two ways
        .{ .text = null },
    });
    try expectAll(.{ .exe = build_options.returned_zig_exe, .src = build_options.returned_zig_src }, &.{
        .{ .text = "42" },
        .{ .text = "2.5" },
        .{ .text = null },
    });
}

test "ide debugger: what a function returned is over with the next step, and a name in Watch" {
    var s: Session = undefined;
    try s.init(.{ .exe = build_options.returned_exe, .src = c_src }, "stop");
    defer s.deinit();
    try send(&s, "step_out");
    try send(&s, "step_out");
    const watched = try s.rows(0, "watches", &.{"$returned + 1"}, &.{.{ "$returned + 1", "43" }});
    try testing.expectEqualStrings("43", try Session.valueOf(watched, "$returned + 1"));
    // the agents' tool has it too
    const status = try agent_call.call(&s.f, s.arena.allocator(), "debug_status", null);
    const value = try agent_call.get(try agent_call.get(try agent_call.get(status, "stop"), "returned"), "value");
    try testing.expectEqualStrings("42", value.string);
    try send(&s, "step_over");
    try testing.expectEqual(null, watch_rows.find(try s.rows(0, "locals", &.{}, &.{}), name));
    try s.kill();
}
