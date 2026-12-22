//! Test helpers: a project whose Zig server is the fake language server
//! `zig build test` builds, with a file of it open in a text tab.

const std = @import("std");
const build_options = @import("build_options");
const frame_test = @import("frame.zig");
const Settings = @import("../../project/Settings.zig");

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;

/// Steps until `cond` holds, for five seconds at most.
pub fn waitFor(f: *Fixture, comptime cond: fn (*Fixture) bool) !void {
    for (0..500) |_| {
        try f.step();
        if (cond(f)) return;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

pub fn running(f: *Fixture) bool {
    const s = f.frame.servers.get(.zig) orelse return false;
    return s.state == .running;
}

/// Writes the project's settings, naming the fake server for Zig.
fn writeSettings(a: std.mem.Allocator, dir: Io.Dir) !void {
    const io = testing.io;
    const cwd = try std.process.currentPathAlloc(io, a);
    var settings: Settings = .init(testing.allocator);
    defer settings.deinit();
    settings.zig_server = try testing.allocator.dupe(u8, try Io.Dir.path.resolveAlloc(a, &.{ cwd, build_options.fake_lsp_exe }));
    const text = try settings.write(testing.allocator);
    defer testing.allocator.free(text);
    try dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = text });
}

/// Makes the project in `tmp` with the file `name` holding `data`, opens
/// it in `f` and the file in a text tab, and waits for the server; the
/// file's path, in `a`.
pub fn open(f: *Fixture, a: std.mem.Allocator, tmp: *testing.TmpDir, name: []const u8, data: []const u8) ![]const u8 {
    const io = testing.io;
    try writeSettings(a, tmp.dir);
    try tmp.dir.writeFile(io, .{ .sub_path = name, .data = data });
    f.frame.io = io;
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    const path = try a.print("{s}/{s}", .{ root, name });
    try f.frame.openFile(path);
    try waitFor(f, running);
    return path;
}

pub fn textOf(a: std.mem.Allocator, f: *Fixture, path: []const u8) ![]const u8 {
    const doc = f.frame.documents.find(path) orelse return error.TestUnexpectedResult;
    return doc.buf.slice(a, .{ .min = 0, .max = doc.buf.len() });
}
