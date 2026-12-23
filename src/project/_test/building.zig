//! Tests: the project's build run by the Zig that runs these tests, on a
//! small project that prints and fails on purpose; its output taken as it
//! comes and its problems read from it.

const std = @import("std");
const build_options = @import("build_options");
const Project = @import("../Project.zig");
const Settings = @import("../Settings.zig");

const testing = std.testing;
const Io = std.Io;

const build_zig =
    \\const std = @import("std");
    \\pub fn build(b: *std.Build) void {
    \\    std.debug.print("hello from the build\n", .{});
    \\    const exe = b.addExecutable(.{ .name = "broken", .root_module = b.createModule(.{
    \\        .root_source_file = b.path("src/main.zig"),
    \\        .target = b.graph.host,
    \\    }) });
    \\    b.installArtifact(exe);
    \\}
    \\
;

const main_zig =
    \\pub fn main() void {
    \\    oops();
    \\}
    \\
;

/// Makes the project in `dir`: a build that prints when it is configured
/// (Zig keeps the configuration), and a program whose line 2 calls what
/// is not there, at column 5; its settings name the Zig that runs these
/// tests.
pub fn makeBroken(io: Io, dir: Io.Dir) !void {
    try dir.writeFile(io, .{ .sub_path = "build.zig", .data = build_zig });
    try dir.createDirPath(io, "src");
    try dir.writeFile(io, .{ .sub_path = "src/main.zig", .data = main_zig });
    var buf: [Io.Dir.max_path_bytes + 16]u8 = undefined;
    const settings = try std.fmt.bufPrint(&buf, "zig: \"{f}\"\n", .{std.zig.fmtString(build_options.zig_exe)});
    try dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = settings });
}

test "build: a failing build's output and problems" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try makeBroken(io, tmp.dir);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = try Io.Dir.cwd().realPathFileAlloc(io, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}), a);

    var p = try Project.open(testing.allocator, io, root);
    defer p.deinit();
    try p.startBuild(io, .build, .{});
    try testing.expect(p.build.running());
    try testing.expectEqualStrings("build", p.build.argv[1]);
    try testing.expectEqual(@as(usize, 2), p.build.argv.len);
    try waitBuilt(io, &p);

    try testing.expect(!p.build.succeeded());
    const out = p.build.output.items;
    try testing.expect(std.mem.find(u8, out, "compile exe broken") != null);
    const found = p.build.problemsFound();
    try testing.expect(found.len >= 1);
    const first = found[0];
    try testing.expectEqualStrings(try Io.Dir.path.resolveAlloc(a, &.{ root, "src", "main.zig" }), first.path);
    try testing.expectEqual(@as(u32, 2), first.line);
    try testing.expectEqual(@as(u32, 5), first.column);
    try testing.expect(std.mem.find(u8, first.message, "oops") != null);

    // clearing forgets them; the run step is the settings' or `run`
    p.build.clear();
    try testing.expectEqual(@as(usize, 0), p.build.problemsFound().len);
    try testing.expectEqualStrings("run", p.settings.runStep());
}

/// Polls until the build ends, for three minutes at most.
fn waitBuilt(io: Io, p: *Project) !void {
    for (0..9000) |_| {
        if (try p.build.poll() and !p.build.running()) return;
        try (Io.Clock.Duration{ .raw = .fromMilliseconds(20), .clock = .awake }).sleep(io);
    }
    return error.Timeout;
}
