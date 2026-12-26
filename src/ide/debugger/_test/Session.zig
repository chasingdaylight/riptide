//! A test program run through the window's frame to a marked line: without
//! a window, in a job of its own that a watchdog ends.

const std = @import("std");
const build_options = @import("build_options");
const rstd = @import("rstd");
const dbg_test = @import("debugger.zig");
const engine_harness = @import("../../../debug/engine/_test/harness.zig");
const eval = @import("../../../debug/eval/__root__.zig");
const frame_test = @import("../../_test/frame.zig");
const Engine = @import("../Engine.zig");
const Settings = @import("../../../project/Settings.zig");
const watch_rows = @import("../watch/text_rows.zig");
const watch_views = @import("../watch/views.zig");

const Session = @This();
const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;
const Job = rstd.windows.job.Job;

tmp: testing.TmpDir,
arena: std.heap.ArenaAllocator,
job: Job,
dog: dbg_test.Watchdog,
woke: Io.Event,
f: Fixture,
view: eval.viz.View,
/// The program's source, as a breakpoint names it.
src: []const u8,
/// The breakpoint's line.
line: u32,

/// Runs `program` to its line marked `mark`.
pub fn init(s: *Session, program: engine_harness.Program, mark: []const u8) !void {
    return s.initWith(program, mark, "");
}

/// `init`, the breakpoint with `condition`.
pub fn initWith(s: *Session, program: engine_harness.Program, mark: []const u8, condition: []const u8) !void {
    return s.begin(program, mark, condition, false);
}

/// `initWith`, the source a copy in the folder `moved` of the project, to
/// which a file path map brings the folder it was built in.
pub fn initMoved(s: *Session, program: engine_harness.Program, mark: []const u8, condition: []const u8) !void {
    return s.begin(program, mark, condition, true);
}

fn begin(s: *Session, program: engine_harness.Program, mark: []const u8, condition: []const u8, moved: bool) !void {
    const io = testing.io;
    s.tmp = testing.tmpDir(.{});
    errdefer s.tmp.cleanup();
    s.arena = .init(testing.allocator);
    errdefer s.arena.deinit();
    const a = s.arena.allocator();
    const cwd = try std.process.currentPathAlloc(io, a);
    s.src = try settingsPath(a, cwd, program.src);
    s.line = try engine_harness.markedLine(program.src, mark);
    var map: []const u8 = "";
    if (moved) {
        const built = Io.Dir.path.dirname(s.src) orelse return error.TestUnexpectedResult;
        const name = Io.Dir.path.basename(program.src);
        try s.tmp.dir.createDirPath(io, "moved");
        try s.tmp.dir.writeFile(io, .{ .sub_path = try a.print("moved/{s}", .{name}), .data = try Io.Dir.cwd().readFileAlloc(io, program.src, a, .limited(1 << 20)) });
        const to = try settingsPath(a, cwd, try a.print(".zig-cache/tmp/{s}/moved", .{s.tmp.sub_path}));
        map = try a.print("file_path_map: {{ source: \"{s}\", dest: \"{s}\" }}\n", .{ built, to });
        s.src = try a.print("{s}/{s}", .{ to, name });
    }
    const settings = try a.print("{s}target: {{ executable: \"{s}\", enabled: 1 }}\nbreakpoint: {{ source_location: \"{s}:{d}\", condition: \"{s}\" }}\n", .{ map, try settingsPath(a, cwd, program.exe), s.src, s.line, condition });
    try s.tmp.dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = settings });

    s.job = try .create();
    errdefer s.job.close();
    s.dog = .{ .job = s.job };
    s.dog.thread = try std.Thread.spawn(.{}, dbg_test.Watchdog.watch, .{&s.dog});
    errdefer s.dog.end();
    s.woke = .unset;
    s.view = .init(testing.allocator);
    errdefer s.view.deinit();
    try s.f.init();
    errdefer s.f.deinit();
    s.f.frame.io = io;
    const root = try a.print(".zig-cache/tmp/{s}", .{s.tmp.sub_path});
    s.f.frame.debugger.engine = try Engine.start(testing.allocator, io, .{
        .converter = &.{build_options.converter_exe},
        .rdis_dir = try a.print("{s}/rdis", .{root}),
        .job = s.job.handle,
        .launch_job = s.job.handle,
        .wake = dbg_test.wakeTest,
        .wake_ctx = &s.woke,
    });
    try s.f.frame.queue.push("open_project", .{ .string = root });
    try s.f.step();
    try s.f.frame.queue.push("run", .{});
    try s.stepUntil(dbg_test.stoppedWithPlace);
}

pub fn deinit(s: *Session) void {
    s.f.deinit();
    s.endRest();
}

/// Ends all but the frame.
pub fn endRest(s: *Session) void {
    s.view.deinit();
    s.dog.end();
    s.job.close();
    s.arena.deinit();
    s.tmp.cleanup();
}

pub fn stepUntil(s: *Session, comptime cond: fn (*Fixture) bool) !void {
    return dbg_test.stepUntil(&s.f, &s.woke, cond);
}

/// The rows of `query` at frame `i` once each row named in `wants` says
/// its value, since memory not yet read reads as zeros or fails; after ten
/// seconds as they are.
pub fn rows(s: *Session, i: usize, query: []const u8, watches: []const []const u8, wants: []const [2][]const u8) ![]watch_rows.Row {
    s.f.frame.debugger.stack.selected = i;
    const ev = &s.f.frame.debugger.tables.evaluator;
    var found: []watch_rows.Row = &.{};
    for (0..50) |_| {
        try s.f.step();
        var in = watch_views.inputOf(&s.f.frame);
        if (watches.len != 0) in.watches = watches;
        ev.invalidate();
        const c = try ev.scope(0, in);
        found = try watch_rows.of(c, s.arena.allocator(), &s.view, &ev.rules, query);
        ev.release();
        for (wants) |w| {
            const r = watch_rows.find(found, w[0]) orelse break;
            if (!std.mem.eql(u8, r.value, w[1])) break;
        } else return found;
        s.woke.waitTimeout(testing.io, .{ .duration = .{ .raw = .fromMilliseconds(200), .clock = .awake } }) catch {};
        s.woke.reset();
    }
    return found;
}

pub fn valueOf(found: []const watch_rows.Row, name: []const u8) ![]const u8 {
    const r = watch_rows.find(found, name) orelse return error.TestUnexpectedResult;
    return r.value;
}

/// Ends the program.
pub fn kill(s: *Session) !void {
    try s.f.frame.queue.push("kill_all", .{});
    try s.f.step();
}

/// A path for the settings: absolute, with forward slashes.
fn settingsPath(a: std.mem.Allocator, cwd: []const u8, p: []const u8) ![]const u8 {
    const full = try Io.Dir.path.resolveAlloc(a, &.{ cwd, p });
    std.mem.replaceScalar(u8, full, '\\', '/');
    return full;
}
