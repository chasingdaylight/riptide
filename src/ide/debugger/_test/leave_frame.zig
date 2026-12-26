//! Return From Frame and Restart Frame (#869) through the window's frame,
//! on `leave_frame.c`: from `lf_stop`, the function that called it is left
//! or begun again.

const std = @import("std");
const build_options = @import("build_options");
const Program = @import("../../../debug/engine/_test/harness.zig").Program;
const frame_test = @import("../../_test/frame.zig");
const Session = @import("Session.zig");

const testing = std.testing;
const src = build_options.leave_frame_src;

/// The stop the frame waits for comes after this message.
var after_msg: @import("../../../debug/engine/__root__.zig").MsgId = 0;

fn stepped(f: *frame_test.Fixture) bool {
    const d = &f.frame.debugger;
    const ls = d.last_stop orelse return false;
    return !d.running and ls.msg_id > after_msg and stackThere(f);
}

fn stackThere(f: *frame_test.Fixture) bool {
    const d = &f.frame.debugger;
    return d.stack.done and !d.place_pending and d.stopped != null;
}

/// Runs or steps to the next stop.
fn send(s: *Session, command: []const u8) !void {
    after_msg = s.f.frame.debugger.next_msg_id - 1;
    try s.f.frame.queue.push(command, .{});
    try s.stepUntil(stepped);
}

/// Gives the command `name` for the frame above the stopped one's; what the
/// status bar says of it.
fn leave(s: *Session, name: []const u8, value: []const u8) ![]const u8 {
    s.f.frame.debugger.stack.selected = 1;
    try s.f.frame.queue.push(name, .{ .string = value });
    try s.f.step();
    const said = try s.arena.allocator().dupe(u8, s.f.frame.status);
    try s.stepUntil(stackThere);
    return said;
}

fn expectSaid(said: []const u8, part: []const u8) !void {
    if (std.mem.find(u8, said, part) == null) return testing.expectEqualStrings(part, said);
}

fn expectIn(s: *Session, function: []const u8) !void {
    try testing.expectEqualStrings(function, s.f.frame.debugger.stack.rows[0].place.procedure);
}

fn expectValue(s: *Session, i: usize, expr: []const u8, value: []const u8) !void {
    const found = try s.rows(i, "query:watches", &.{expr}, &.{.{ expr, value }});
    try testing.expectEqualStrings(value, try Session.valueOf(found, expr));
}

fn expectReturns(program: Program) !void {
    var s: Session = undefined;
    try s.init(program, "leave_stop");
    defer s.deinit();
    try s.stepUntil(stackThere);
    // an expression of the frame that is left
    try expectSaid(try leave(&s, "return_from_frame_with_value", "a + fifth * 10"), "Returned from lf_sum to main; no destructor ran");
    try expectIn(&s, "main");
    try expectValue(&s, 0, "$returned", "51");
    try send(&s, "run");
    try expectSaid(try leave(&s, "return_from_frame_with_value", "nothing_there"), "Not returned: nothing_there has no value");
    try expectIn(&s, "lf_stop");
    try expectSaid(try leave(&s, "return_from_frame_with_value", "-0.75"), "Returned from lf_half");
    try send(&s, "run");
    // in 32 bits it takes its parameters off the stack
    try expectSaid(try leave(&s, "return_from_frame_with_value", "-2"), "Returned from lf_popped");
    try send(&s, "run");
    try expectSaid(try leave(&s, "return_from_frame", ""), "Returned from lf_changed");
    try send(&s, "run");
    try expectSaid(try leave(&s, "return_from_frame_with_value", "1"), "A value of the function's type is not given");
    try send(&s, "step_out");
    try send(&s, "step_out");
    // what main has of them
    try expectValue(&s, 0, "sum", "51");
    try expectValue(&s, 0, "half", "-0.75");
    try expectValue(&s, 0, "popped", "-2");
    try s.kill();
}

test "ide debugger: a frame is returned from at once with a value" {
    try expectReturns(.{ .exe = build_options.leave_frame_exe, .src = src });
    try expectReturns(.{ .exe = build_options.leave_frame_dwarf_exe, .src = src });
}

test "ide debugger: a 32-bit frame is returned from at once with a value" {
    try expectReturns(.{ .exe = build_options.leave_frame_x86_exe, .src = src });
    try expectReturns(.{ .exe = build_options.leave_frame_x86_dwarf_exe, .src = src });
}

fn expectRestarts(program: Program) !void {
    var s: Session = undefined;
    try s.init(program, "leave_stop");
    defer s.deinit();
    try s.stepUntil(stackThere);
    try expectSaid(try leave(&s, "restart_frame", ""), "lf_sum begins again; what it did stays done");
    try expectIn(&s, "lf_sum");
    try send(&s, "run");
    // with all it was given
    try expectValue(&s, 1, "lf_count", "0");
    for ([_][2][]const u8{ .{ "a", "1" }, .{ "text[0] == 'a'", "1" }, .{ "scale", "0.5" }, .{ "at.y", "4" }, .{ "fifth", "5" }, .{ "sixth", "6" } }) |w| {
        const found = try s.rows(1, "query:watches", &.{w[0]}, &.{w});
        const got = try Session.valueOf(found, w[0]);
        try testing.expect(std.mem.eql(u8, got, w[1]) or std.mem.eql(u8, got, "true"));
    }
    try send(&s, "run");
    try expectSaid(try leave(&s, "restart_frame", ""), "lf_half begins again");
    try send(&s, "run");
    try expectValue(&s, 1, "v", "3.0");
    try send(&s, "run");
    try send(&s, "run");
    try expectSaid(try leave(&s, "restart_frame", ""), "The parameter v may no longer be as it was given");
    try expectIn(&s, "lf_stop");
    try send(&s, "run");
    try expectSaid(try leave(&s, "restart_frame", ""), "The function returns a structure in memory");
    try send(&s, "step_out");
    try send(&s, "step_out");
    // what main had of the calls begun twice
    try expectValue(&s, 0, "sum", "117");
    try expectValue(&s, 0, "half", "1.5");
    try s.kill();
}

test "ide debugger: a frame is begun again with what it was given" {
    try expectRestarts(.{ .exe = build_options.leave_frame_exe, .src = src });
    try expectRestarts(.{ .exe = build_options.leave_frame_dwarf_exe, .src = src });
}

test "ide debugger: a member function is begun again, and a 32-bit one is not" {
    var s: Session = undefined;
    try s.init(.{ .exe = build_options.returned_cpp_exe, .src = build_options.returned_cpp_src }, "stop");
    {
        defer s.deinit();
        try s.stepUntil(stackThere);
        try expectSaid(try leave(&s, "restart_frame", ""), "begins again");
        try send(&s, "run");
        try expectValue(&s, 1, "side", "4");
        try s.kill();
    }
    try s.init(.{ .exe = build_options.leave_frame_x86_exe, .src = src }, "leave_stop");
    defer s.deinit();
    try s.stepUntil(stackThere);
    try expectSaid(try leave(&s, "restart_frame", ""), "Restart Frame is for 64-bit programs");
    try s.kill();
}
