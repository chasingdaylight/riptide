//! Tests: the test step run through Zig's protocols (#336), by the Zig that
//! runs these tests, on a small project whose tests pass, are skipped,
//! fail, leak, print and crash; and the messages of the protocols framed
//! and read without a process.

const std = @import("std");
const sysinfo = @import("builtin");
const build_options = @import("build_options");
const win32 = @import("rstd").win32.everything;
const zig_protocol = @import("../zig_protocol.zig");
const test_results = @import("../test_results.zig");
const Project = @import("../Project.zig");
const Settings = @import("../Settings.zig");
const test_launch = @import("../test_launch.zig");

const testing = std.testing;
const Io = std.Io;

const build_zig =
    \\const std = @import("std");
    \\pub fn build(b: *std.Build) void {
    \\    const step = b.step("test", "Runs the tests");
    \\    for ([_][]const u8{ "a.zig", "b.zig" }) |file| {
    \\        const t = b.addTest(.{ .root_module = b.createModule(.{
    \\            .root_source_file = b.path(file),
    \\            .target = b.graph.host,
    \\        }) });
    \\        step.dependOn(&b.addRunArtifact(t).step);
    \\    }
    \\}
    \\
;

const a_zig =
    \\const std = @import("std");
    \\test "passes" {}
    \\test "skipped" {
    \\    return error.SkipZigTest;
    \\}
    \\test "fails" {
    \\    try std.testing.expectEqual(4, 2 + 3);
    \\}
    \\test "leaks" {
    \\    _ = try std.testing.allocator.alloc(u8, 3);
    \\}
    \\test "prints" {
    \\    std.debug.print("said by the test\n", .{});
    \\}
    \\
;

// cspell:ignore kaboom
const b_zig =
    \\test "crashes" {
    \\    @panic("kaboom");
    \\}
    \\test "after the crash" {}
    \\
;

fn makeProject(io: Io, dir: Io.Dir) !void {
    try dir.writeFile(io, .{ .sub_path = "build.zig", .data = build_zig });
    try dir.writeFile(io, .{ .sub_path = "a.zig", .data = a_zig });
    try dir.writeFile(io, .{ .sub_path = "b.zig", .data = b_zig });
    var buf: [Io.Dir.max_path_bytes + 16]u8 = undefined;
    const settings = try std.fmt.bufPrint(&buf, "zig: \"{f}\"\n", .{std.zig.fmtString(build_options.zig_exe)});
    try dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = settings });
}

fn find(r: test_results.Results, short: []const u8) !test_results.Test {
    for (r.tests) |t| if (std.mem.eql(u8, t.shortName(), short)) return t;
    return error.TestUnexpectedResult;
}

test "test run: every test through the test runner's protocol" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try makeProject(io, tmp.dir);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = try Io.Dir.cwd().realPathFileAlloc(io, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}), a);

    var p = try Project.open(testing.allocator, io, root);
    defer p.deinit();

    // listed first, without running them
    try p.startBuild(io, .list_tests, .{});
    try testing.expectEqualStrings("--listen=-", p.build.argv[2]);
    try waitEnded(io, &p);
    var r = p.build.tests;
    try testing.expectEqual(@as(usize, 2), r.binaries.len);
    try testing.expectEqual(@as(usize, 7), r.tests.len);
    for (r.tests) |t| try testing.expectEqual(test_results.Status.not_run, t.status);
    try testing.expect(std.mem.find(u8, r.binaries[0].name, "a.zig") != null);

    try p.startBuild(io, .@"test", .{});
    try waitEnded(io, &p);
    r = p.build.tests;
    try testing.expectEqual(@as(usize, 7), r.tests.len);
    try testing.expectEqual(test_results.Status.pass, (try find(r, "passes")).status);
    try testing.expect((try find(r, "passes")).ns != null);
    try testing.expectEqual(test_results.Status.skip, (try find(r, "skipped")).status);
    const failed = try find(r, "fails");
    try testing.expectEqual(test_results.Status.fail, failed.status);
    try testing.expectEqual(@as(u32, 7), (failed.place orelse return error.TestUnexpectedResult).line);
    const leaked = try find(r, "leaks");
    try testing.expect(leaked.leaks != 0 and leaked.failed());
    try testing.expect(std.mem.find(u8, (try find(r, "prints")).output, "said by the test") != null);
    // the binary that crashed started again for the test after it
    const crashed = try find(r, "crashes");
    try testing.expectEqual(test_results.Status.crash, crashed.status);
    try testing.expect(std.mem.find(u8, crashed.output, "kaboom") != null);
    try testing.expectEqual(test_results.Status.pass, (try find(r, "after the crash")).status);
    const c = r.counts();
    try testing.expectEqual(@as(u32, 3), c.pass);
    try testing.expectEqual(@as(u32, 1), c.fail);
    try testing.expectEqual(@as(u32, 1), c.crash);
    try testing.expectEqual(@as(u32, 1), c.leaked);
    try testing.expectEqual(@as(u32, 1), c.skip);
    try testing.expectEqualStrings("3 passed, 1 failed, 1 crashed, 1 leaked, 1 skipped", try test_results.line(a, c));
    try testing.expect(!p.build.succeeded());
    // the failures in the output, as the build writes them
    try testing.expect(std.mem.find(u8, p.build.output.items, "error: 'a.test.fails' failed:") != null);
}

test "test run: a step that is not there" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try makeProject(io, tmp.dir);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try tmp.dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = try a.print("zig: \"{f}\"\ntest_step: nothing\n", .{std.zig.fmtString(build_options.zig_exe)}) });
    const root = try Io.Dir.cwd().realPathFileAlloc(io, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}), a);
    var p = try Project.open(testing.allocator, io, root);
    defer p.deinit();
    try p.startBuild(io, .@"test", .{});
    try waitEnded(io, &p);
    try testing.expect(!p.build.succeeded());
    try testing.expect(std.mem.find(u8, p.build.output.items, "no step named nothing") != null);
}

const step_build_zig =
    \\const std = @import("std");
    \\pub fn build(b: *std.Build) void {
    \\    const step = b.step("test", "Runs the tests");
    \\    const t = b.addTest(.{ .root_module = b.createModule(.{
    \\        .root_source_file = b.path("c.zig"),
    \\        .target = b.graph.host,
    \\    }) });
    \\    const run = b.addRunArtifact(t);
    \\    run.setCwd(b.path("data"));
    \\    run.setEnvironmentVariable("RIPTIDE_TEST_VALUE", "set by the step");
    \\    step.dependOn(&run.step);
    \\}
    \\
;

const c_zig =
    \\const std = @import("std");
    \\test "environment" {
    \\    const v = try std.testing.environ.getAlloc(std.testing.allocator, "RIPTIDE_TEST_VALUE");
    \\    defer std.testing.allocator.free(v);
    \\    try std.testing.expectEqualStrings("set by the step", v);
    \\}
    \\test "folder" {
    \\    const f = try std.Io.Dir.cwd().openFile(std.testing.io, "marker.txt", .{});
    \\    f.close(std.testing.io);
    \\}
    \\test "never ends" {
    \\    try (std.Io.Clock.Duration{ .raw = .fromSeconds(60), .clock = .awake }).sleep(std.testing.io);
    \\}
    \\test "after the time limit" {}
    \\test "seed" {
    \\    try std.testing.expectEqual(@as(u32, 42), std.testing.random_seed);
    \\}
    \\
;

test "test run: the run step's folder and environment, the time limit and the seed" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try tmp.dir.writeFile(io, .{ .sub_path = "build.zig", .data = step_build_zig });
    try tmp.dir.writeFile(io, .{ .sub_path = "c.zig", .data = c_zig });
    try tmp.dir.createDirPath(io, "data");
    try tmp.dir.writeFile(io, .{ .sub_path = "data/marker.txt", .data = "" });
    const settings = try a.print("zig: \"{f}\"\ncurrent_configuration: limit\nconfiguration: {{name: limit, options: \"--test-timeout 3s --seed=42\"}}\n", .{std.zig.fmtString(build_options.zig_exe)});
    try tmp.dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = settings });
    const root = try Io.Dir.cwd().realPathFileAlloc(io, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}), a);
    var p = try Project.open(testing.allocator, io, root);
    defer p.deinit();

    try p.startBuild(io, .@"test", .{});
    const from: Io.Clock.Timestamp = .now(io, .awake);
    try waitEnded(io, &p);
    const r = p.build.tests;
    try testing.expectEqual(test_results.Status.pass, (try find(r, "environment")).status);
    try testing.expectEqual(test_results.Status.pass, (try find(r, "folder")).status);
    // ended at the limit, and the binary started again for the test after it
    try testing.expectEqual(test_results.Status.timeout, (try find(r, "never ends")).status);
    try testing.expectEqual(test_results.Status.pass, (try find(r, "after the time limit")).status);
    try testing.expectEqualStrings("4 passed, 1 timed out", try test_results.line(a, r.counts()));
    try testing.expect(from.durationTo(.now(io, .awake)).raw.toSeconds() < 50);
    try testing.expect(std.mem.find(u8, p.build.output.items, "error: 'c.test.never ends' timed out:") != null);
    // the seed given, in the failed command as the build writes it
    try testing.expect(std.mem.find(u8, p.build.output.items, "failed command: cd ") != null);
    try testing.expect(std.mem.find(u8, p.build.output.items, " --seed=0x2a --listen=-") != null);
    try testing.expect(std.mem.find(u8, p.build.output.items, "--cache-dir=") != null);
}

const dll_build_zig =
    \\const std = @import("std");
    \\pub fn build(b: *std.Build) void {
    \\    const step = b.step("test", "Runs the tests");
    \\    const lib = b.addLibrary(.{ .name = "twice", .linkage = .dynamic, .root_module = b.createModule(.{
    \\        .root_source_file = b.path("twice.zig"),
    \\        .target = b.graph.host,
    \\    }) });
    \\    const t = b.addTest(.{ .root_module = b.createModule(.{
    \\        .root_source_file = b.path("d.zig"),
    \\        .target = b.graph.host,
    \\    }) });
    \\    t.root_module.linkLibrary(lib);
    \\    step.dependOn(&b.addRunArtifact(t).step);
    \\}
    \\
;

const twice_zig =
    \\export fn twice(x: i32) i32 {
    \\    return 2 * x;
    \\}
    \\
;

const d_zig =
    \\const std = @import("std");
    \\extern fn twice(x: i32) i32;
    \\test "calls the DLL" {
    \\    try std.testing.expectEqual(@as(i32, 84), twice(42));
    \\}
    \\
;

test "test run: a test binary finds the DLL it links" {
    if (sysinfo.os.tag != .windows) return error.SkipZigTest;
    // should it not, Windows ends it without a message box
    _ = win32.SetErrorMode(win32.SEM_FAILCRITICALERRORS);
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try tmp.dir.writeFile(io, .{ .sub_path = "build.zig", .data = dll_build_zig });
    try tmp.dir.writeFile(io, .{ .sub_path = "twice.zig", .data = twice_zig });
    try tmp.dir.writeFile(io, .{ .sub_path = "d.zig", .data = d_zig });
    try tmp.dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = try a.print("zig: \"{f}\"\n", .{std.zig.fmtString(build_options.zig_exe)}) });
    const root = try Io.Dir.cwd().realPathFileAlloc(io, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}), a);
    var p = try Project.open(testing.allocator, io, root);
    defer p.deinit();
    try p.startBuild(io, .@"test", .{});
    try waitEnded(io, &p);
    try testing.expectEqual(test_results.Status.pass, (try find(p.build.tests, "calls the DLL")).status);
    // not found beside the binary, so through `PATH`
    const bin_dir = Io.Dir.path.dirname(p.build.tests.binaries[0].path) orelse return error.TestUnexpectedResult;
    try testing.expectError(error.FileNotFound, Io.Dir.cwd().access(io, try Io.Dir.path.join(a, &.{ bin_dir, "twice.dll" }), .{}));
}

test "test launch: the seed as the build reads it" {
    try testing.expectEqual(@as(?u32, 42), test_launch.seed(&.{ "zig", "build", "--seed=42" }));
    try testing.expectEqual(@as(?u32, 42), test_launch.seed(&.{"--seed=0x2a"}));
    try testing.expectEqual(@as(?u32, null), test_launch.seed(&.{"--seed=-1"}));
    try testing.expectEqual(@as(?u32, null), test_launch.seed(&.{ "--", "--seed=42" }));
    try testing.expectEqual(@as(?u32, null), test_launch.seed(&.{ "--seed", "42" }));
}

test "test launch: the time limit as the build reads it" {
    try testing.expectEqual(@as(?u64, 3 * std.time.ns_per_s), test_launch.timeout(&.{ "zig", "build", "--test-timeout", "3s" }));
    try testing.expectEqual(@as(?u64, 1500 * std.time.ns_per_ms), test_launch.timeout(&.{ "--test-timeout", "1.5second" }));
    try testing.expectEqual(@as(?u64, 250 * std.time.ns_per_ms), test_launch.timeout(&.{ "--test-timeout", "250ms" }));
    try testing.expectEqual(@as(?u64, null), test_launch.timeout(&.{ "--test-timeout", "3" }));
    try testing.expectEqual(@as(?u64, null), test_launch.timeout(&.{ "--test-timeout", "3days" }));
    try testing.expectEqual(@as(?u64, null), test_launch.timeout(&.{ "--", "--test-timeout", "3s" }));
    try testing.expectEqual(@as(?u64, null), test_launch.timeout(&.{"--test-timeout"}));
}

/// Polls until the run ends, for three minutes at most.
fn waitEnded(io: Io, p: *Project) !void {
    for (0..9000) |_| {
        _ = try p.build.poll();
        if (!p.build.running()) return;
        try (Io.Clock.Duration{ .raw = .fromMilliseconds(20), .clock = .awake }).sleep(io);
    }
    return error.Timeout;
}

test "zig protocol: messages framed and read" {
    const gpa = testing.allocator;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    try zig_protocol.writeRunTest(gpa, &out, 7);
    try zig_protocol.writeBuildSteps(gpa, &out, &.{ 3, 9 });
    // a client's messages have the same frame as a server's
    const first = zig_protocol.next(out.items) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(@as(usize, 12), first.len);
    try testing.expectEqual(@as(u32, 7), std.mem.readInt(u32, first.message.body[0..4], .little));
    const second = zig_protocol.next(out.items[first.len..]) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(@as(usize, 8 + 16), second.len);
    try testing.expectEqual(@as(u32, 2), std.mem.readInt(u32, second.message.body[0..4], .little));
    try testing.expectEqual(@as(u32, 9), std.mem.readInt(u32, second.message.body[12..16], .little));
    // not all of it yet
    try testing.expect(zig_protocol.next(out.items[0 .. first.len - 1]) == null);

    // a test binary's metadata, as `std.zig.Server` writes it
    var buf: [256]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    var server: std.zig.Server = .{ .in = undefined, .out = &w };
    try server.serveTestMetadata(.{ .names = &.{ 1, 10 }, .expected_panic_msgs = &.{ 0, 0 }, .string_bytes = "\x00a.test.x\x00a.test.yy\x00" });
    const m = zig_protocol.next(w.buffered()) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(zig_protocol.Tag.test_metadata, m.message.tag);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const names = try zig_protocol.testNames(arena.allocator(), m.message.body);
    try testing.expectEqual(@as(usize, 2), names.len);
    try testing.expectEqualStrings("a.test.x", names[0]);
    try testing.expectEqualStrings("a.test.yy", names[1]);
    try testing.expectError(error.Malformed, zig_protocol.testNames(arena.allocator(), m.message.body[0..10]));
}
