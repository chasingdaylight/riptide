//! For the tests: windows' frames opened one after another, or beside one
//! another, on projects in a folder of the test's own.

const std = @import("std");
const frame_test = @import("../../_test/frame.zig");
const Frame = @import("../../Frame.zig");
const Session = @import("../Session.zig");
const Store = @import("../Store.zig");
const unfinished = @import("../../unfinished.zig");

const testing = std.testing;
const gpa = testing.allocator;
pub const Fixture = frame_test.Fixture;

const Rig = @This();

io: std.Io,
tmp: testing.TmpDir,
arena: std.heap.ArenaAllocator,
/// Whole paths.
root: []const u8,
sessions: []const u8,
/// Where the copies of saves go, for those of them that did not end.
saving: ?[]const u8 = null,

/// With the projects `p` and `q`, each with an `a.zig` and a `b.txt`.
pub fn init(r: *Rig, io: std.Io) !void {
    r.* = .{ .io = io, .tmp = testing.tmpDir(.{ .iterate = true }), .arena = .init(gpa), .root = "", .sessions = "" };
    const arena = r.arena.allocator();
    r.root = try r.tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    r.sessions = try r.path("sessions");
    for ([_][]const u8{ "p", "q" }) |p| {
        try r.tmp.dir.createDirPath(testing.io, p);
        try r.put(try arena.print("{s}/a.zig", .{p}), "fn a() void {\n    b();\n    b();\n}\n");
        try r.put(try arena.print("{s}/b.txt", .{p}), "one\ntwo\nthree\n");
    }
}

pub fn deinit(r: *Rig) void {
    r.arena.deinit();
    r.tmp.cleanup();
}

pub fn path(r: *Rig, sub: []const u8) ![]const u8 {
    return std.Io.Dir.path.resolveAlloc(r.arena.allocator(), &.{ r.root, sub });
}

pub fn put(r: *Rig, sub: []const u8, data: []const u8) !void {
    try r.tmp.dir.writeFile(testing.io, .{ .sub_path = sub, .data = data });
}

/// A window on the project `project`, or the one used last.
pub fn open(r: *Rig, f: *Fixture, project: ?[]const u8) !void {
    return r.openUser(f, project, null);
}

pub fn openUser(r: *Rig, f: *Fixture, project: ?[]const u8, user: ?[]const u8) !void {
    try f.initUser(gpa, user);
    errdefer f.deinit();
    f.h.size = .{ .x = 1200, .y = 900 };
    f.frame.bind(r.io);
    try Session.begin(&f.frame, r.sessions, if (project) |p| try r.path(p) else null, false);
    if (r.saving) |folder| {
        f.frame.keepCopiesIn(folder);
        try unfinished.open(&f.frame);
    }
    for (0..3) |_| try f.step();
}

/// The window closes, as `Interface` has it; whether it asked nothing.
pub fn close(_: *Rig, f: *Fixture) !bool {
    const kept = try Session.keep(&f.frame);
    f.deinit();
    return kept;
}

pub fn keep(_: *Rig, f: *Fixture) !bool {
    return Session.keep(&f.frame);
}

pub fn show(r: *Rig, f: *Fixture, sub: []const u8) !void {
    try f.frame.queue.push("open", .{ .string = try r.path(sub) });
    for (0..3) |_| try f.step();
}

/// The text of `sub`, which is open.
pub fn textOf(r: *Rig, f: *Fixture, sub: []const u8) ![]const u8 {
    const d = f.frame.documents.find(try r.path(sub)) orelse return error.TestUnexpectedResult;
    return d.buf.slice(r.arena.allocator(), .{ .max = d.buf.len() });
}

/// The bytes of the session's file of `project`.
pub fn bytes(r: *Rig, project: []const u8) ![]u8 {
    const arena = r.arena.allocator();
    return std.Io.Dir.cwd().readFileAlloc(testing.io, try r.filePath(project), arena, .unlimited);
}

pub fn filePath(r: *Rig, project: []const u8) ![]const u8 {
    return Store.pathOf(r.arena.allocator(), r.sessions, if (project.len != 0) try r.path(project) else "");
}

/// How many files of the sessions' end in `ending`.
pub fn count(r: *Rig, ending: []const u8) !usize {
    var dir = try std.Io.Dir.cwd().openDir(testing.io, r.sessions, .{ .iterate = true });
    defer dir.close(testing.io);
    var n: usize = 0;
    var it = dir.iterate();
    while (try it.next(testing.io)) |e| n += @intFromBool(std.mem.endsWith(u8, e.name, ending));
    return n;
}
