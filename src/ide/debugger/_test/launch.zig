//! Tests: a target that is run shows the Output view, where its output goes,
//! and one that cannot be started says so in the status bar and leaves
//! nothing running; the working folder's project resolves its paths
//! against that folder (#352).

const std = @import("std");
const build_options = @import("build_options");
const rstd = @import("rstd");
const dbg_test = @import("debugger.zig");
const frame_test = @import("../../_test/frame.zig");
const output_view = @import("../../output_view.zig");
const problems_view = @import("../../problems_view.zig");
const projects = @import("../../projects.zig");
const Engine = @import("../Engine.zig");
const Settings = @import("../../../project/Settings.zig");

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;
const Job = rstd.windows.job.Job;

fn failed(f: *Fixture) bool {
    return !f.frame.debugger.active() and std.mem.startsWith(u8, f.frame.status, "There was an error starting");
}

test "ide debugger: a target that cannot be started says so and does not stay running" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try tmp.dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = "target: { executable: \"missing.exe\", enabled: 1 }\n" });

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
    try f.select(problems_view.name);
    try testing.expectEqualStrings(problems_view.name, f.shownBeside(output_view.name) orelse "");
    try f.frame.queue.push("run", .{});
    try dbg_test.stepUntil(&f, &woke, failed);
    try testing.expectEqualStrings(output_view.name, f.shownBeside(output_view.name) orelse "");
    // the program named with the project's folder
    try testing.expect(std.mem.endsWith(u8, f.frame.status, "missing.exe: Windows could not start it"));
    try testing.expect(std.mem.find(u8, f.frame.status, &tmp.sub_path) != null);
    try testing.expect(!f.frame.debugger.running);
}

test "ide debugger: the working folder's project has the folder as its root" {
    const io = testing.io;
    var ps: projects.Projects = .init(testing.allocator);
    defer ps.deinit();
    const p = try ps.get(io);
    const cwd = try std.process.currentPathAlloc(io, testing.allocator);
    defer testing.allocator.free(cwd);
    try testing.expect(Io.Dir.path.isAbsolute(p.root));
    try testing.expectEqualStrings(cwd, p.root);
}
