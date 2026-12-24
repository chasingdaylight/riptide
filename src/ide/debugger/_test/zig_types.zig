//! Tests: Zig's slices, optionals, error unions and tagged unions in the
//! Locals view of the Zig test program stopped at a breakpoint (#257).
const std = @import("std");
const build_options = @import("build_options");
const rstd = @import("rstd");
const eval = @import("../../../debug/eval/__root__.zig");
const dbg_test = @import("debugger.zig");
const engine_harness = @import("../../../debug/engine/_test/harness.zig");
const frame_test = @import("../../_test/frame.zig");
const watch_rows = @import("../watch/text_rows.zig");
const watch_views = @import("../watch/views.zig");
const Engine = @import("../Engine.zig");
const Settings = @import("../../../project/Settings.zig");

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;
const Job = rstd.windows.job.Job;

fn stoppedAtBreakpoint(f: *Fixture) bool {
    const s = f.frame.debugger.stopped orelse return false;
    return s.place != null and !f.frame.debugger.place_new;
}

fn absolute(a: std.mem.Allocator, cwd: []const u8, p: []const u8) ![]const u8 {
    const full = try Io.Dir.path.resolveAlloc(a, &.{ cwd, p });
    std.mem.replaceScalar(u8, full, '\\', '/');
    return full;
}

fn valueOf(rows: []const watch_rows.Row, name: []const u8) ![]const u8 {
    const r = watch_rows.find(rows, name) orelse return error.TestUnexpectedResult;
    return r.value;
}

/// The rows of `query` once each row named in `wants` says its value:
/// memory not yet read fails to read, and a hook's choice made then shows
/// the wrong side. Checked before the next scope, which reuses their memory.
fn settled(f: *Fixture, woke: *Io.Event, a: std.mem.Allocator, view: *eval.viz.View, query: []const u8, watches: []const []const u8, wants: []const [2][]const u8) ![]watch_rows.Row {
    const ev = &f.frame.debugger.tables.evaluator;
    var rows: []watch_rows.Row = &.{};
    for (0..50) |_| {
        try f.step();
        var in = watch_views.inputOf(&f.frame);
        if (watches.len != 0) in.watches = watches;
        ev.invalidate();
        const c = try ev.scope(0, in);
        rows = try watch_rows.of(c, a, view, &ev.rules, query);
        ev.release();
        var all = true;
        for (wants) |w| {
            const ok = if (watch_rows.find(rows, w[0])) |r| std.mem.eql(u8, r.value, w[1]) else false;
            if (!ok) all = false;
        }
        if (all) return rows;
        woke.waitTimeout(testing.io, .{ .duration = .{ .raw = .fromMilliseconds(200), .clock = .awake } }) catch {};
        woke.reset();
    }
    return rows;
}

test "ide debugger zig types: a slice, a string, optionals, error unions and tagged unions as Zig means them" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cwd = try std.process.currentPathAlloc(io, a);
    const src = try absolute(a, cwd, build_options.debuggee_zig_src);
    const line = try engine_harness.markedLine(build_options.debuggee_zig_src, "views_end");
    const settings = try a.print("target: {{ executable: \"{s}\", enabled: 1 }}\nbreakpoint: {{ source_location: \"{s}:{d}\" }}\n", .{ try absolute(a, cwd, build_options.debuggee_zig_exe), src, line });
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

    var view: eval.viz.View = .init(testing.allocator);
    defer view.deinit();
    // each as its type view or hook shows it
    const rows = try settled(&f, &woke, a, &view, "query:locals", &.{}, &.{ .{ "maybe", "13" }, .{ "shape", "13" } });
    try testing.expectEqualStrings("[13, 14, 15]", try valueOf(rows, "slice"));
    try testing.expect(std.mem.startsWith(u8, try valueOf(rows, "name"), "\"zed\""));
    try testing.expectEqualStrings("13", try valueOf(rows, "maybe"));
    try testing.expectEqualStrings("\"null\"", try valueOf(rows, "none"));
    try testing.expectEqualStrings("13", try valueOf(rows, "good"));
    try testing.expect(std.mem.endsWith(u8, try valueOf(rows, "bad"), "error.Worse (145)"));
    try testing.expectEqualStrings("13", try valueOf(rows, "shape"));
    try testing.expectEqualStrings("\".none\"", try valueOf(rows, "blank"));
    // a slice indexed as its elements; `raw` the members as they are
    const ws = try settled(&f, &woke, a, &view, "query:watches", &.{ "slice[1]", "raw(maybe)", "raw(shape).tag" }, &.{.{ "slice[1]", "14" }});
    try testing.expectEqualStrings("14", try valueOf(ws, "slice[1]"));
    try testing.expectEqualStrings("{13, 1}", try valueOf(ws, "raw(maybe)"));
    try testing.expect(std.mem.endsWith(u8, try valueOf(ws, "raw(shape).tag"), ".square (1)"));

    try f.frame.queue.push("kill_all", .{});
    try f.step();
}
