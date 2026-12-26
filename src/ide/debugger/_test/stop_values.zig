//! What a stop leaves besides the variables, through the window's frame on
//! the engine's test programs.

const std = @import("std");
const build_options = @import("build_options");
const frame_test = @import("../../_test/frame.zig");
const Session = @import("Session.zig");
const commands = @import("../commands.zig");
const exception_codes = @import("../../../debug/engine/__root__.zig").exception_codes;
const watch_rows = @import("../watch/text_rows.zig");

const testing = std.testing;

fn atException(f: *frame_test.Fixture) bool {
    const d = &f.frame.debugger;
    const e = d.last_stop orelse return false;
    return !d.running and e.cause == .interrupted_by_exception and d.stack.done;
}

fn atTemplate(f: *frame_test.Fixture) bool {
    const e = f.frame.debugger.last_stop orelse return false;
    return atException(f) and std.mem.startsWith(u8, e.thrown.type_name, "shapes::box");
}

test "ide debugger: the object a C++ exception threw is Locals' first row and a name in Watch" {
    var s: Session = undefined;
    try s.init(.{ .exe = build_options.thrown_exe, .src = build_options.thrown_src }, "plain");
    defer s.deinit();
    const p = if (s.f.frame.projects.current) |*x| x else return error.TestUnexpectedResult;
    for ([_][]const u8{ "win32_gnu_cpp_exception", "win32_cpp_exception" }) |name| {
        p.settings.debugging.exception_filters.set(exception_codes.indexOfSetting(name) orelse return error.TestUnexpectedResult);
    }
    // the line has the function that throws too
    p.settings.debugging.breakpoints.clearRetainingCapacity();
    try testing.expectEqual(null, watch_rows.find(try s.rows(0, "locals", &.{}, &.{}), "$exception"));
    try s.f.frame.queue.push("run", .{});
    try s.stepUntil(atException);
    const why = try commands.stopWhy(s.arena.allocator(), s.f.frame.debugger.last_stop);
    try testing.expectEqualStrings("Stopped by a C++ exception: shapes::plain", why);
    const want = [2][]const u8{ "$exception", "{41}" };
    const locals = try s.rows(0, "locals", &.{}, &.{want});
    try testing.expectEqualStrings("{41}", try Session.valueOf(locals, "$exception"));
    try testing.expectEqualStrings("$exception", locals[0].expr);
    const watched = try s.rows(0, "watches", &.{"$exception.number + 1"}, &.{.{ "$exception.number + 1", "42" }});
    try testing.expectEqualStrings("42", try Session.valueOf(watched, "$exception.number + 1"));
    // a template, whose name a PDB spaces another way
    try s.f.frame.queue.push("run", .{});
    try s.stepUntil(atTemplate);
    const box = try s.rows(0, "locals", &.{}, &.{.{ "$exception", "{[1, 2]}" }});
    try testing.expectEqualStrings("{[1, 2]}", try Session.valueOf(box, "$exception"));
    try s.kill();
}
