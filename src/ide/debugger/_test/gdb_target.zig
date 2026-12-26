//! A project's target behind a gdb server (#820), here the guest of the
//! engine's tests: run into a breakpoint, stepped, and ended.

const std = @import("std");
const build_options = @import("build_options");
const rstd = @import("rstd");
const dbg_test = @import("debugger.zig");
const frame_test = @import("../../_test/frame.zig");
const Engine = @import("../Engine.zig");
const Settings = @import("../../../project/Settings.zig");
const Guest = @import("../../../debug/engine/_test/guest.zig").Guest;
const markedLine = @import("../../../debug/engine/_test/harness.zig").markedLine;

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;
const Job = rstd.windows.job.Job;

fn atBreakpoint(f: *Fixture) bool {
    return std.mem.startsWith(u8, f.frame.status, "Stopped at a breakpoint at guest.c:");
}

fn stepped(f: *Fixture) bool {
    return std.mem.startsWith(u8, f.frame.status, "Stopped at guest.c:");
}

fn over(f: *Fixture) bool {
    return !f.frame.debugger.active() and !f.frame.debugger.running;
}

fn refused(f: *Fixture) bool {
    return over(f) and std.mem.startsWith(u8, f.frame.status, "There was an error connecting to");
}

test "ide debugger: a target behind a gdb server is run, stepped and ended" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = testing.io;
    const job: Job = try .create();
    defer job.close();
    var dog: dbg_test.Watchdog = .{ .job = job };
    dog.thread = try std.Thread.spawn(.{}, dbg_test.Watchdog.watch, .{&dog});
    defer dog.end();
    var woke: Io.Event = .unset;

    const guest = try Guest.start(testing.allocator, io, build_options.guest_elf, 0, 0);
    var ended = false;
    var f: Fixture = undefined;
    try f.init();
    defer if (!ended) f.deinit();
    f.frame.io = io;
    f.frame.debugger.engine = try Engine.start(testing.allocator, io, .{
        .converter = &.{build_options.converter_exe},
        .rdis_dir = try a.print(".zig-cache/tmp/{s}/rdis", .{tmp.sub_path}),
        .job = job.handle,
        .launch_job = job.handle,
        .wake = dbg_test.wakeTest,
        .wake_ctx = &woke,
    });
    const exe = try Io.Dir.cwd().realPathFileAlloc(io, build_options.guest_elf, a);
    const src = try Io.Dir.cwd().realPathFileAlloc(io, build_options.guest_src, a);
    for ([_][]u8{ exe, src }) |p| std.mem.replaceScalar(u8, p, '\\', '/');
    const line = try markedLine(build_options.guest_src, "add_sum");
    try tmp.dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = try a.print(
        \\target: {{ executable: "{s}", gdb: "{s}", enabled: 1 }}
        \\breakpoint: {{ source_location: "{s}:{d}:1" }}
        \\
    , .{ exe, guest.where(), src, line }) });
    try f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    try f.step();
    try f.frame.queue.push("run", .{});
    try dbg_test.stepUntil(&f, &woke, atBreakpoint);
    try testing.expect(std.mem.endsWith(u8, f.frame.status, try a.print("guest.c:{d}", .{line})));
    try f.frame.queue.push("step_over", .{});
    try dbg_test.stepUntil(&f, &woke, stepped);
    try testing.expect(std.mem.endsWith(u8, f.frame.status, try a.print("guest.c:{d}", .{line + 1})));
    try f.frame.queue.push("kill_all", .{});
    try dbg_test.stepUntil(&f, &woke, over);
    try testing.expectEqualStrings("Ended the target", f.frame.status);
    // the server takes one debugger
    try f.frame.queue.push("run", .{});
    try dbg_test.stepUntil(&f, &woke, refused);
    ended = true;
    f.deinit();
    try testing.expectEqual(.killed, try guest.finish());
}
