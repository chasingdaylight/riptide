//! Step Into Function, the choice of a line's call to go into, through the
//! window's frame on one of the engine's test programs (#868).

const std = @import("std");
const build_options = @import("build_options");
const engine = @import("../../../debug/engine/__root__.zig");
const engine_harness = @import("../../../debug/engine/_test/harness.zig");
const frame_test = @import("../../_test/frame.zig");
const palette_items = @import("../../palette_items.zig");
const Session = @import("Session.zig");

const testing = std.testing;
const src = build_options.step_targets_src;

/// The stop the frame waits for comes after this message.
var after_msg: engine.MsgId = 0;

fn stepped(f: *frame_test.Fixture) bool {
    const d = &f.frame.debugger;
    const ls = d.last_stop orelse return false;
    return d.stopped != null and !d.running and ls.msg_id > after_msg and !d.place_pending and d.stack.done and d.stack.rows.len != 0;
}

const Test = struct {
    s: Session = undefined,
    arena: std.heap.ArenaAllocator = .init(testing.allocator),

    fn init(t: *Test, exe: []const u8, mark: []const u8) !void {
        try t.s.init(.{ .exe = exe, .src = src }, mark);
    }

    fn deinit(t: *Test) void {
        t.s.deinit();
        t.arena.deinit();
    }

    /// Runs the command, which lists the calls named, and chooses `i`.
    fn choose(t: *Test, names: []const []const u8, i: usize) !void {
        const fr = &t.s.f.frame;
        try fr.queue.push("step_into_function", .{});
        try t.s.f.step();
        try testing.expect(fr.lister.open);
        const list = try palette_items.of(fr, t.arena.allocator());
        errdefer for (list) |x| std.debug.print("{s} ({s})\n", .{ x.name, x.detail });
        try testing.expectEqual(names.len, list.len);
        for (names, list) |n, x| try testing.expect(std.mem.startsWith(u8, x.name, n));
        fr.lister.open = false;
        try t.go(list[i].string);
    }

    fn go(t: *Test, string: []const u8) !void {
        after_msg = t.s.f.frame.debugger.next_msg_id - 1;
        try t.s.f.frame.queue.push("step_into_function", .{ .string = string });
        try t.s.stepUntil(stepped);
    }

    fn step(t: *Test, command: []const u8) !void {
        after_msg = t.s.f.frame.debugger.next_msg_id - 1;
        try t.s.f.frame.queue.push(command, .{});
        try t.s.stepUntil(stepped);
    }

    fn expectIn(t: *Test, function: []const u8) !void {
        const p = t.s.f.frame.debugger.stack.rows[0].place;
        try testing.expectEqualStrings(function, p.procedure);
    }

    fn expectAt(t: *Test, mark: []const u8) !void {
        try testing.expectEqual(try engine_harness.markedLine(src, mark), t.s.f.frame.debugger.stack.rows[0].place.line);
    }
};

fn severalCalls(exe: []const u8) !void {
    var t: Test = .{};
    try t.init(exe, "several");
    defer t.deinit();
    try t.choose(&.{ "st_g", "st_h", "st_f" }, 1);
    try t.expectIn("st_h");
    try t.step("step_out");
    try t.expectAt("several");
    // the line's one call left
    try t.go("");
    try t.expectIn("st_f");
    try t.step("step_out");
    try t.step("step_over");
    try t.expectAt("indirect");
    // through a pointer, known by its instruction
    try t.choose(&.{ "call", "st_h", "st_f" }, 0);
    try t.expectIn("st_g");
    try t.s.kill();
}

test "ide step into function: one of a line's calls is chosen" {
    try severalCalls(build_options.step_targets_exe);
}

test "ide step into function: with DWARF, and in a 32-bit program" {
    try severalCalls(build_options.step_targets_dwarf_exe);
    try severalCalls(build_options.step_targets_x86_exe);
}

test "ide step into function: a call of the function run again within the line is not taken" {
    var t: Test = .{};
    try t.init(build_options.step_targets_exe, "within");
    defer t.deinit();
    const p = if (t.s.f.frame.projects.current) |*x| x else return error.TestUnexpectedResult;
    p.settings.debugging.breakpoints.items[0].enabled = false;
    try t.choose(&.{ "st_again", "st_h" }, 1);
    try t.expectIn("st_h");
    try testing.expectEqualStrings("main", t.s.f.frame.debugger.stack.rows[2].place.procedure);
    try t.s.kill();
}

test "ide step into function: a function of another module, and a call not come to" {
    var t: Test = .{};
    try t.init(build_options.step_targets_exe, "import");
    defer t.deinit();
    try t.choose(&.{ "strlen", "st_h" }, 0);
    try t.expectIn("strlen");
    try t.step("step_out");
    try t.expectAt("import");
    try t.step("step_over");
    try t.expectAt("skipped");
    try t.go("");
    try t.expectAt("after");
    try t.s.kill();
}
