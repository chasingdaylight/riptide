//! Tests: a program's debug strings and standard output in the Output
//! view, its standard input from a file, and its exceptions in the status
//! bar, as its project's filters say, with the module and the nearest
//! line of a stop in a system module, through the window's frame (#259,
//! #427).
const std = @import("std");
const build_options = @import("build_options");
const rstd = @import("rstd");
const dbg_test = @import("debugger.zig");
const frame_test = @import("../../_test/frame.zig");
const engine_harness = @import("../../../debug/engine/_test/harness.zig");
const Engine = @import("../Engine.zig");
const Settings = @import("../../../project/Settings.zig");

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;
const Job = rstd.windows.job.Job;

fn stoppedByException(f: *Fixture) bool {
    const ls = f.frame.debugger.last_stop orelse return false;
    const s = f.frame.debugger.stopped orelse return false;
    return ls.cause == .interrupted_by_exception and s.place != null and !f.frame.debugger.place_new;
}

/// A stop by an exception whose place is looked up, found or not: one in
/// a system module has none.
fn exceptionSettled(f: *Fixture) bool {
    const d = &f.frame.debugger;
    const ls = d.last_stop orelse return false;
    return ls.cause == .interrupted_by_exception and d.stopped != null and !d.place_pending and !d.place_new and !d.place_none;
}

fn atNullRead(f: *Fixture) bool {
    const ls = f.frame.debugger.last_stop orelse return false;
    return stoppedByException(f) and ls.exception_code == 0xc0000005;
}

fn outputShows(f: *Fixture) bool {
    var buf: [256]u8 = undefined;
    const b = &f.frame.output.buf;
    const n: usize = @intCast(@min(b.len(), buf.len));
    for (0..n) |i| buf[i] = b.byteAt(i);
    return std.mem.find(u8, buf[0..n], "deb: in hello") != null;
}

fn ended(f: *Fixture) bool {
    return !f.frame.debugger.active();
}

/// Runs the exceptions program in a project with `extra` settings and
/// its target's `target_extra`, until `until`.
fn runProgram(f: *Fixture, a: std.mem.Allocator, woke: *Io.Event, dir: testing.TmpDir, target_extra: []const u8, extra: []const u8, comptime until: fn (*Fixture) bool) !void {
    const io = testing.io;
    const cwd = try std.process.currentPathAlloc(io, a);
    const exe = try Io.Dir.path.resolveAlloc(a, &.{ cwd, build_options.debuggee_exceptions_exe });
    std.mem.replaceScalar(u8, exe, '\\', '/');
    const settings = try a.print("target: {{ executable: \"{s}\", enabled: 1{s} }}\n{s}", .{ exe, target_extra, extra });
    try dir.dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = settings });
    try f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}", .{dir.sub_path}) });
    try f.step();
    try f.frame.queue.push("run", .{});
    try dbg_test.stepUntil(f, woke, until);
}

fn withEngine(f: *Fixture, a: std.mem.Allocator, job: Job, woke: *Io.Event, dir: testing.TmpDir) !void {
    f.frame.io = testing.io;
    f.frame.debugger.engine = try Engine.start(testing.allocator, testing.io, .{
        .converter = &.{build_options.converter_exe},
        .rdis_dir = try a.print(".zig-cache/tmp/{s}/rdis", .{dir.sub_path}),
        .job = job.handle,
        .launch_job = job.handle,
        .wake = dbg_test.wakeTest,
        .wake_ctx = woke,
    });
}

test "ide exceptions: debug strings and standard output in the Output view, a null read in the status bar" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const job: Job = try .create();
    defer job.close();
    var dog: dbg_test.Watchdog = .{ .job = job };
    dog.thread = try std.Thread.spawn(.{}, dbg_test.Watchdog.watch, .{&dog});
    defer dog.end();
    var woke: Io.Event = .unset;
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try withEngine(&f, a, job, &woke, tmp);

    try tmp.dir.writeFile(testing.io, .{ .sub_path = "in.txt", .data = "hello\n" });
    try runProgram(&f, a, &woke, tmp, ", arguments: \"stdin\", stdin_path: \"in.txt\"", "", stoppedByException);
    try testing.expect(std.mem.startsWith(u8, f.frame.status, "Stopped by an exception: Access violation reading from address 0x0 at exceptions.c:"));
    try dbg_test.stepUntil(&f, &woke, outputShows);
    var out: std.ArrayList(u8) = .empty;
    for (0..@intCast(f.frame.output.buf.len())) |i| try out.append(a, f.frame.output.buf.byteAt(i));
    try testing.expect(std.mem.find(u8, out.items, "deb: one\ndeb: two\n") != null);
    try f.frame.queue.push("kill_all", .{});
    try dbg_test.stepUntil(&f, &woke, ended);
}

test "ide exceptions: a code turned on in the project stops the program where it handles it" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const job: Job = try .create();
    defer job.close();
    var dog: dbg_test.Watchdog = .{ .job = job };
    dog.thread = try std.Thread.spawn(.{}, dbg_test.Watchdog.watch, .{&dog});
    defer dog.end();
    var woke: Io.Event = .unset;
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try withEngine(&f, a, job, &woke, tmp);

    try runProgram(&f, a, &woke, tmp, "", "win32_integer_division_by_zero: 1\n", exceptionSettled);
    // it stops in RaiseException, in a module with no debug info: the status names it and main's line
    const call = try engine_harness.markedLine(build_options.debuggee_exceptions_src, "raise");
    const st = f.frame.status;
    try testing.expect(std.mem.startsWith(u8, st, "Stopped by an exception: 0xc0000094 (Integer Division By Zero) in "));
    try testing.expect(std.mem.find(u8, st, try a.print("; the nearest line is exceptions.c:{d} in main (frame ", .{call})) != null);
    // its handler is given it, and the program goes on to the null read
    try f.frame.queue.push("run_with_exception", .{});
    try dbg_test.stepUntil(&f, &woke, atNullRead);
    try f.frame.queue.push("kill_all", .{});
    try dbg_test.stepUntil(&f, &woke, ended);
}
