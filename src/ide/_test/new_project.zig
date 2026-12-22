//! Tests: New Project runs `zig init`, by the Zig that runs these tests as
//! the open project names it, in folders of a test's own, and opens the
//! folder made as the project; without a folder it asks for one.

const std = @import("std");
const build_options = @import("build_options");
const frame_test = @import("frame.zig");
const text_view = @import("../text_view.zig");
const Settings = @import("../../project/Settings.zig");

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;

/// Steps until `zig init` ends, for three minutes at most.
fn waitMade(f: *Fixture) !void {
    for (0..9000) |_| {
        try f.step();
        if (f.frame.new_project.process == null) return;
        try (Io.Clock.Duration{ .raw = .fromMilliseconds(20), .clock = .awake }).sleep(testing.io);
    }
    return error.Timeout;
}

test "ide new project: zig init in a folder made, then opened" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try tmp.dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = try a.print("zig: \"{f}\"\n", .{std.zig.fmtString(build_options.zig_exe)}) });
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();

    // asked for
    try f.frame.queue.push("new_project", .{});
    try f.step();
    const selected = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    const t = f.frame.textTab(selected.id) orelse return error.TestUnexpectedResult;
    const st = try f.frame.panel_frame.states.get(text_view.TabState, t.id);
    try testing.expect(st.query.open and st.query.kind == .new_project);
    try f.key(.esc, 0);

    try f.frame.queue.push("new_project", .{ .string = try Io.Dir.path.join(a, &.{ root, "made", "app" }) });
    try f.step();
    try waitMade(&f);
    for ([_][]const u8{ "build.zig", "build.zig.zon", "src/main.zig", Settings.file_name }) |name| {
        _ = try tmp.dir.statFile(io, try a.print("made/app/{s}", .{name}), .{});
    }
    // the new project keeps the Zig, and is open
    const settings = try tmp.dir.readFileAlloc(io, "made/app/" ++ Settings.file_name, a, .limited(1 << 16));
    try testing.expect(std.mem.find(u8, settings, "zig:") != null);
    const p = if (f.frame.projects.current) |*p| p else return error.TestUnexpectedResult;
    try testing.expect(std.mem.endsWith(u8, p.root, "app"));
    const out = try f.frame.output.buf.slice(a, .{ .min = 0, .max = f.frame.output.buf.len() });
    try testing.expect(std.mem.find(u8, out, "zig init in") != null);

    // the minimal template
    try f.frame.queue.push("new_minimal_project", .{ .string = try Io.Dir.path.join(a, &.{ root, "small" }) });
    try f.step();
    try waitMade(&f);
    _ = try tmp.dir.statFile(io, "small/build.zig", .{});
    try testing.expectError(error.FileNotFound, tmp.dir.statFile(io, "small/src/root.zig", .{}));
}
