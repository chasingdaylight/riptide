//! Step Into past the functions the settings name, through the window's
//! frame on one of the engine's test programs (#867).

const std = @import("std");
const build_options = @import("build_options");
const engine = @import("../../../debug/engine/__root__.zig");
const engine_harness = @import("../../../debug/engine/_test/harness.zig");
const frame_test = @import("../../_test/frame.zig");
const Session = @import("Session.zig");

const testing = std.testing;
const src = build_options.step_past_src;

/// The stop the frame waits for comes after this message.
var after_msg: engine.MsgId = 0;

fn stepped(f: *frame_test.Fixture) bool {
    const d = &f.frame.debugger;
    const ls = d.last_stop orelse return false;
    const s = d.stopped orelse return false;
    return !d.running and ls.msg_id > after_msg and s.place != null and !d.place_new;
}

const Where = union(enum) { mark: []const u8, function: []const u8 };

/// `command`, which is to stop at `where` in `step_past.c`.
fn expectStep(s: *Session, command: []const u8, where: Where) !void {
    after_msg = s.f.frame.debugger.next_msg_id - 1;
    try s.f.frame.queue.push(command, .{});
    try s.stepUntil(stepped);
    const st = s.f.frame.debugger.stopped orelse return error.TestUnexpectedResult;
    const p = st.place orelse return error.TestUnexpectedResult;
    switch (where) {
        .mark => |m| try testing.expectEqual(try engine_harness.markedLine(src, m), p.line),
        .function => |name| try testing.expectEqualStrings(name, p.procedure),
    }
}

test "ide stepping: Step Into goes past the functions and files the project names" {
    var s: Session = undefined;
    try s.init(.{ .exe = build_options.step_past_exe, .src = src }, "direct");
    defer s.deinit();
    const p = if (s.f.frame.projects.current) |*x| x else return error.TestUnexpectedResult;
    const list = &p.settings.debugging.steps_past;
    try list.append(p.settings.debugging.arena.allocator(), .{ .function = "sp_skip*" });
    try expectStep(&s, "step_into", .{ .function = "sp_wanted" });
    try expectStep(&s, "step_out", .{ .mark = "direct" });
    try expectStep(&s, "step_into", .{ .mark = "indirect" });
    // where the call goes is known once it is made
    try expectStep(&s, "step_into", .{ .function = "sp_wanted" });
    try expectStep(&s, "step_out", .{ .mark = "indirect" });
    try expectStep(&s, "step_into", .{ .mark = "last" });
    // the line's end, not the function its last call goes to
    try expectStep(&s, "step_into", .{ .mark = "after" });
    try s.kill();
}

test "ide stepping: Step Into past a file, and into it by instructions" {
    var s: Session = undefined;
    try s.init(.{ .exe = build_options.step_past_exe, .src = src }, "last");
    defer s.deinit();
    s.f.frame.user_debugging.steps_past = &.{.{ .file = "**/_TEST/step_*.c" }};
    try expectStep(&s, "step_into", .{ .mark = "after" });
    try s.kill();
}

test "ide stepping: Step Into past a namespace's functions" {
    var s: Session = undefined;
    try s.init(.{ .exe = build_options.step_past_cpp_exe, .src = build_options.step_past_cpp_src }, "direct");
    defer s.deinit();
    s.f.frame.user_debugging.steps_past = &.{.{ .function = "tools::*" }};
    try expectStep(&s, "step_into", .{ .function = "sq_wanted" });
    try s.kill();
}
