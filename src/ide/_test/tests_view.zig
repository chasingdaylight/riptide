//! Tests: Run Tests runs the build's test step through the test runner's
//! protocol, by the Zig that runs these tests, on a small project with a
//! test that passes, one skipped and one that fails; the Tests view shows
//! every test with its time, and Return on the failure goes to its line;
//! the failed test runs again, and the selected test alone (#341).

const std = @import("std");
const build_options = @import("build_options");
const frame_test = @import("frame.zig");
const tests_view = @import("../tests_view.zig");
const Settings = @import("../../project/Settings.zig");
const Project = @import("../../project/Project.zig");
const test_results = @import("../../project/test_results.zig");

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;

const build_zig =
    \\const std = @import("std");
    \\pub fn build(b: *std.Build) void {
    \\    const t = b.addTest(.{ .name = "app", .root_module = b.createModule(.{
    \\        .root_source_file = b.path("main.zig"),
    \\        .target = b.graph.host,
    \\    }) });
    \\    b.step("test", "Runs the tests").dependOn(&b.addRunArtifact(t).step);
    \\}
    \\
;

const main_zig =
    \\const std = @import("std");
    \\test "passes" {}
    \\test "skipped" {
    \\    return error.SkipZigTest;
    \\}
    \\test "fails" {
    \\    try std.testing.expectEqual(4, 2 + 3);
    \\}
    \\
;

test "ide tests view: a run's tests, and going to a failure" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try tmp.dir.writeFile(io, .{ .sub_path = "build.zig", .data = build_zig });
    try tmp.dir.writeFile(io, .{ .sub_path = "main.zig", .data = main_zig });
    try tmp.dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = try a.print("zig: \"{f}\"\n", .{std.zig.fmtString(build_options.zig_exe)}) });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    try f.step();
    try f.frame.queue.push("run_tests", .{});
    try f.step();
    const p = if (f.frame.projects.current) |*p| p else return error.TestUnexpectedResult;
    try testing.expectEqualStrings("--listen=-", p.build.argv[2]);
    for (0..9000) |_| {
        try f.step();
        if (!p.build.running() and f.frame.tests.seen != 0) break;
        try (Io.Clock.Duration{ .raw = .fromMilliseconds(20), .clock = .awake }).sleep(io);
    } else return error.Timeout;

    const r = p.build.tests;
    try testing.expectEqual(@as(usize, 1), r.binaries.len);
    try testing.expectEqual(@as(usize, 3), r.tests.len);
    const c = r.counts();
    try testing.expectEqual(@as(u32, 1), c.pass);
    try testing.expectEqual(@as(u32, 1), c.skip);
    try testing.expectEqual(@as(u32, 1), c.fail);
    try testing.expectEqualStrings("fails", r.tests[2].shortName());
    try testing.expectEqual(@as(u32, 7), (r.tests[2].place orelse return error.TestUnexpectedResult).line);
    // the times kept for the next run's progress
    try testing.expectEqual(@as(u32, 3), f.frame.tests.times.count());
    try testing.expect(std.mem.startsWith(u8, f.frame.status, "Tests: 1 passed, 1 failed"));

    // the Tests tab, focused; Return on the failure opens its file at the line
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(tests_view.name, tab.view);
    const st = try f.frame.panel_frame.states.get(tests_view.TabState, tab.id);
    // the binary's row, then its tests
    st.cursor[1] = 4;
    try f.step();
    try f.key(.@"return", 0);
    try f.step();
    const shown = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expect(std.mem.endsWith(u8, shown.expr, "main.zig"));

    // the failed test again: the others keep their results, their times too
    const passed_ns = (try find(p.build.tests, "passes")).ns;
    try f.frame.queue.push("run_failed_tests", .{});
    try waitTests(io, &f, p);
    try testing.expectEqual(test_results.Status.fail, (try find(p.build.tests, "fails")).status);
    try testing.expectEqual(passed_ns, (try find(p.build.tests, "passes")).ns);
    try testing.expectEqual(test_results.Status.skip, (try find(p.build.tests, "skipped")).status);
    try testing.expectEqual(@as(usize, 3), p.build.tests.tests.len);
    // the selection followed the failed test through the run
    try f.step();
    try testing.expectEqual(@as(i64, 4), st.cursor[1]);

    // the selected test alone
    const failed_ns = (try find(p.build.tests, "fails")).ns;
    st.cursor[1] = 2;
    try f.step();
    try testing.expectEqualStrings("main.test.passes", (tests_view.selectedPick(&f.frame) orelse return error.TestUnexpectedResult).name);
    try f.frame.queue.push("run_selected_test", .{});
    try waitTests(io, &f, p);
    try testing.expectEqual(test_results.Status.pass, (try find(p.build.tests, "passes")).status);
    try testing.expectEqual(failed_ns, (try find(p.build.tests, "fails")).ns);
    try testing.expectEqual(test_results.Status.fail, (try find(p.build.tests, "fails")).status);
    try f.step();
    try testing.expectEqualStrings("main.test.passes", (tests_view.selectedPick(&f.frame) orelse return error.TestUnexpectedResult).name);
}

fn find(r: test_results.Results, short: []const u8) !test_results.Test {
    for (r.tests) |t| if (std.mem.eql(u8, t.shortName(), short)) return t;
    return error.TestUnexpectedResult;
}

/// Steps the frame until the run started by the command queued ends.
fn waitTests(io: Io, f: *Fixture, p: *const Project) !void {
    const ended = p.build.tests_ended;
    for (0..9000) |_| {
        try f.step();
        if (!p.build.running() and p.build.tests_ended != ended) return;
        try (Io.Clock.Duration{ .raw = .fromMilliseconds(20), .clock = .awake }).sleep(io);
    }
    return error.Timeout;
}
