//! Tests: Run Tests runs the build's test step, by the Zig that runs these
//! tests, on a small project with a test that passes, one skipped and one
//! that fails; the Tests view shows them, and Return on the failure goes
//! to its line.

const std = @import("std");
const build_options = @import("build_options");
const frame_test = @import("frame.zig");
const tests_view = @import("../tests_view.zig");
const Settings = @import("../../project/Settings.zig");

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
    try testing.expectEqualStrings("--summary", p.build.argv[3]);
    for (0..9000) |_| {
        try f.step();
        if (!p.build.running() and f.frame.tests.ran) break;
        try (Io.Clock.Duration{ .raw = .fromMilliseconds(20), .clock = .awake }).sleep(io);
    } else return error.Timeout;

    const r = &f.frame.tests.value;
    try testing.expectEqual(@as(usize, 1), r.steps.len);
    try testing.expectEqual(@as(u32, 1), r.steps[0].pass);
    try testing.expectEqual(@as(u32, 1), r.steps[0].skip);
    try testing.expectEqual(@as(u32, 1), r.steps[0].fail);
    try testing.expectEqual(@as(usize, 1), r.failures.len);
    try testing.expectEqualStrings("fails", r.failures[0].shortName());
    try testing.expectEqual(@as(u32, 7), (r.failures[0].place orelse return error.TestUnexpectedResult).line);

    // the Tests tab, focused; Return on the failure opens its file at the line
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(tests_view.name, tab.view);
    const st = try f.frame.panel_frame.states.get(tests_view.TabState, tab.id);
    st.cursor[1] = 2;
    try f.step();
    try f.key(.@"return", 0);
    try f.step();
    const shown = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expect(std.mem.endsWith(u8, shown.expr, "main.zig"));
}
