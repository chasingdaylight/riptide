//! Tests: the project's build configurations listed, one made current and
//! written to its settings file, and its options passed to the build run
//! by the Zig that runs these tests.

const std = @import("std");
const build_options = @import("build_options");
const frame_test = @import("frame.zig");
const palette_items = @import("../palette_items.zig");
const Settings = @import("../../project/Settings.zig");

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;

const build_zig =
    \\const std = @import("std");
    \\pub fn build(b: *std.Build) void {
    \\    _ = b.standardOptimizeOption(.{});
    \\}
    \\
;

test "ide configurations: listed, chosen, written, passed to the build" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try tmp.dir.writeFile(io, .{ .sub_path = "build.zig", .data = build_zig });
    const settings = try a.print("zig: \"{f}\"\nconfiguration: {{name: Debug}}\nconfiguration: {{name: Fast, optimize: ReleaseFast}}\n", .{std.zig.fmtString(build_options.zig_exe)});
    try tmp.dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = settings });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    try f.step();

    // listed, the first current
    try f.frame.queue.push("select_configuration", .{});
    try f.step();
    try testing.expect(f.frame.lister.open);
    try testing.expectEqualStrings(palette_items.configurations, f.frame.lister.filter_tag);
    const items = try palette_items.of(&f.frame, a);
    try testing.expectEqual(@as(usize, 2), items.len);
    try testing.expect(std.mem.startsWith(u8, items[0].detail, "current"));
    try f.key(.esc, 0);

    // chosen, and written
    try f.frame.queue.push("select_configuration", .{ .string = "Fast" });
    try f.step();
    try testing.expectEqualStrings("Configuration: Fast", f.frame.status);
    const written = try tmp.dir.readFileAlloc(io, Settings.file_name, a, .limited(1 << 16));
    try testing.expect(std.mem.find(u8, written, "current_configuration: Fast") != null);
    try f.frame.queue.push("select_configuration", .{ .string = "Gone" });
    try f.step();
    try testing.expect(std.mem.startsWith(u8, f.frame.status, "The project has no build configuration named"));

    // its options passed
    try f.frame.queue.push("build", .{});
    try f.step();
    const p = if (f.frame.projects.current) |*p| p else return error.TestUnexpectedResult;
    try testing.expectEqualStrings("-Doptimize=ReleaseFast", p.build.argv[2]);
    for (0..9000) |_| {
        try f.step();
        if (!p.build.running()) break;
        try (Io.Clock.Duration{ .raw = .fromMilliseconds(20), .clock = .awake }).sleep(io);
    } else return error.Timeout;
    try testing.expect(p.build.succeeded());
}
