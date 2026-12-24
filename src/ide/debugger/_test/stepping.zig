//! Tests: the step commands made messages from made-up state, what they
//! say when they cannot step, and a C debuggee stepped over, into and out
//! of lines through the window's frame, then its next statement set (#253).
const std = @import("std");
const build_options = @import("build_options");
const rstd = @import("rstd");
const dbg_test = @import("debugger.zig");
const engine = @import("../../../debug/engine/__root__.zig");
const engine_harness = @import("../../../debug/engine/_test/harness.zig");
const frame_test = @import("../../_test/frame.zig");
const Debugger = @import("../Debugger.zig");
const Engine = @import("../Engine.zig");
const Settings = @import("../../../project/Settings.zig");
const Target = @import("../../../project/debugging.zig").Target;

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;
const Job = rstd.windows.job.Job;

test "ide stepping: Step Into with nothing started launches and stops at the entry point" {
    var d: Debugger = .init(testing.allocator);
    defer d.deinit();
    const targets = [_]Target{.{ .executable = "C:/p/app.exe", .enabled = true }};
    try d.push(.step_into);
    try d.tick(.{ .targets = &targets, .folder = "C:/p" });
    try testing.expectEqual(@as(usize, 2), d.msgs.items.len);
    try testing.expectEqual(engine.MsgKind.launch, d.msgs.items[0].kind);
    try testing.expectEqual(engine.MsgKind.run, d.msgs.items[1].kind);
    try testing.expect(d.msgs.items[1].run_flags.stop_on_entry_point);
}

test "ide stepping: a step with no stopped thread, or while a run goes on, says why" {
    var d: Debugger = .init(testing.allocator);
    defer d.deinit();
    const process: engine.Handle = .{ .index = 2, .gen = 1 };
    try d.apply(&.{.{ .kind = .new_proc, .entity = process }});
    try d.push(.step_over);
    try d.tick(.{});
    try testing.expectEqualStrings("Must have a selected thread to step.", d.user_error orelse "");
    try testing.expectEqual(@as(usize, 0), d.msgs.items.len);
    // a run going on: halt first; a step going on: nothing
    d.user_error = null;
    try d.apply(&.{ .{ .kind = .stopped, .entity = .{ .index = 1, .gen = 1 }, .parent = process }, .{ .kind = .started } });
    try d.push(.step_out);
    try d.tick(.{});
    try testing.expectEqualStrings("Must halt before stepping.", d.user_error orelse "");
    d.user_error = null;
    d.last_run_kind = .step;
    try d.push(.step_out);
    try d.tick(.{});
    try testing.expect(d.user_error == null);
}

/// The stop the frame waits for comes after this message.
var after_msg: engine.MsgId = 0;

fn steppedWithPlace(f: *Fixture) bool {
    const d = &f.frame.debugger;
    const ls = d.last_stop orelse return false;
    if (ls.msg_id <= after_msg or ls.cause != .finished) return false;
    const s = d.stopped orelse return false;
    return s.place != null and !d.place_new;
}

fn placeLine(f: *Fixture) u32 {
    const s = f.frame.debugger.stopped orelse return 0;
    return if (s.place) |p| p.line else 0;
}

fn placeProcedure(f: *Fixture) []const u8 {
    const s = f.frame.debugger.stopped orelse return "";
    return if (s.place) |p| p.procedure else "";
}

fn stoppedAtBreakpoint(f: *Fixture) bool {
    const ls = f.frame.debugger.last_stop orelse return false;
    const s = f.frame.debugger.stopped orelse return false;
    return ls.cause == .user_breakpoint and s.place != null and !f.frame.debugger.place_new;
}

fn placeAt(f: *Fixture) bool {
    const s = f.frame.debugger.stopped orelse return false;
    return s.place != null and !f.frame.debugger.place_new;
}

fn ended(f: *Fixture) bool {
    return !f.frame.debugger.active();
}

/// Runs `name` and waits for the step it sends to stop.
fn stepBy(f: *Fixture, woke: *Io.Event, name: []const u8) !void {
    after_msg = f.frame.debugger.next_msg_id - 1;
    try f.frame.queue.push(name, .{});
    try dbg_test.stepUntil(f, woke, steppedWithPlace);
}

test "ide stepping: F10, F11 and Shift+F11 step a C program through the window, and its next statement is set" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cwd = try std.process.currentPathAlloc(io, a);
    const src = try Io.Dir.path.resolveAlloc(a, &.{ cwd, build_options.debuggee_c_src });
    std.mem.replaceScalar(u8, src, '\\', '/');
    const exe = try Io.Dir.path.resolveAlloc(a, &.{ cwd, build_options.debuggee_c_exe });
    std.mem.replaceScalar(u8, exe, '\\', '/');
    const call = try engine_harness.markedLine(build_options.debuggee_c_src, "middle_call");
    const settings = try a.print("target: {{ executable: \"{s}\", enabled: 1 }}\nbreakpoint: {{ source_location: \"{s}:{d}\" }}\n", .{ exe, src, call });
    try tmp.dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = settings });

    const job: Job = try .create();
    defer job.close();
    var dog: dbg_test.Watchdog = .{ .job = job };
    dog.thread = try std.Thread.spawn(.{}, dbg_test.Watchdog.watch, .{&dog});
    defer dog.end();
    var woke: Io.Event = .unset;

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    f.frame.debugger.engine = try Engine.start(testing.allocator, io, .{
        .converter = &.{build_options.converter_exe},
        .rdis_dir = try a.print("{s}/rdis", .{root}),
        .job = job.handle,
        .launch_job = job.handle,
        .wake = dbg_test.wakeTest,
        .wake_ctx = &woke,
    });
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    try f.frame.queue.push("run", .{});
    try dbg_test.stepUntil(&f, &woke, stoppedAtBreakpoint);
    try testing.expectEqual(call, placeLine(&f));

    // into the call, out of it to its line, over the rest of the line
    try stepBy(&f, &woke, "step_into");
    try testing.expectEqualStrings("deb_inner", placeProcedure(&f));
    try stepBy(&f, &woke, "step_out");
    try testing.expectEqualStrings("deb_middle", placeProcedure(&f));
    try testing.expectEqual(call, placeLine(&f));
    try stepBy(&f, &woke, "step_over");
    try testing.expectEqual(call + 1, placeLine(&f));
    try testing.expect(std.mem.endsWith(u8, f.frame.status, try a.print("debuggee.c:{d}", .{call + 1})));

    // back to the call's line, then over it again
    try f.frame.queue.push("set_next_statement", .{ .string = try a.print("{s}:{d}", .{ src, call }) });
    try dbg_test.stepUntil(&f, &woke, placeAt);
    try testing.expectEqual(call, placeLine(&f));
    try stepBy(&f, &woke, "step_over");
    try testing.expectEqual(call + 1, placeLine(&f));

    try f.frame.queue.push("kill_all", .{});
    try dbg_test.stepUntil(&f, &woke, ended);
}
