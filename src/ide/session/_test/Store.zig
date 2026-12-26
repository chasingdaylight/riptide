//! Tests: where a session's file is, that one window at a time has it, and
//! that a write that fails, at any step, leaves the one there.

const std = @import("std");
const sysinfo = @import("builtin");
const faulty = @import("faulty.zig");
const file = @import("../file.zig");
const Store = @import("../Store.zig");

const testing = std.testing;
const gpa = testing.allocator;
const io = testing.io;

test "ide session store: beside the user's file, in the profile's folder only" {
    if (sysinfo.target.os.tag != .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var environ: std.process.Environ.Map = .init(gpa);
    defer environ.deinit();
    const user = "C:\\Users\\Someone\\AppData\\Roaming\\riptide\\default.riptide_user";
    try testing.expectEqual(null, try Store.folderFor(arena, io, &environ, user));
    try environ.put("USERPROFILE", "c:\\users\\someone");
    try testing.expectEqualStrings("C:\\Users\\Someone\\AppData\\Roaming\\riptide\\default.riptide_sessions", (try Store.folderFor(arena, io, &environ, user)) orelse "");
    try testing.expectEqualStrings("C:\\Users\\Someone\\mine.txt.riptide_sessions", (try Store.folderFor(arena, io, &environ, "C:\\Users\\Someone\\mine.txt")) orelse "");
    for ([_]?[]const u8{ null, "D:\\shared\\a.riptide_user", "C:\\Users\\Someone2\\a.riptide_user", "C:\\Users\\Someone\\..\\Other\\a.riptide_user", "C:\\Users\\Someone" }) |path| {
        try testing.expectEqual(null, try Store.folderFor(arena, io, &environ, path));
    }
}

test "ide session store: a name for people, one for each project" {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const a = try Store.pathOf(arena, "f", "C:\\work\\thing");
    try testing.expect(std.mem.find(u8, a, "thing-") != null and std.mem.endsWith(u8, a, Store.ending));
    try testing.expectEqualStrings(a, try Store.pathOf(arena, "f", "c:/Work/thing"));
    try testing.expect(!std.mem.eql(u8, a, try Store.pathOf(arena, "f", "C:\\play\\thing")));
    try testing.expect(std.mem.find(u8, try Store.pathOf(arena, "f", "C:\\"), "folder-") != null);
    try testing.expect(!std.mem.eql(u8, a, try Store.pathOf(arena, "f", "")));
}

const Rig = struct {
    tmp: testing.TmpDir,
    arena: std.heap.ArenaAllocator,
    folder: []const u8,

    fn init() !Rig {
        var r: Rig = .{ .tmp = testing.tmpDir(.{ .iterate = true }), .arena = .init(gpa), .folder = "" };
        r.folder = try r.arena.allocator().print(".zig-cache/tmp/{s}/s", .{r.tmp.sub_path});
        return r;
    }

    fn deinit(r: *Rig) void {
        r.arena.deinit();
        r.tmp.cleanup();
    }
};

test "ide session store: one window has it, and another once that one lets go" {
    var r: Rig = try .init();
    defer r.deinit();
    var a: Store = try .open(gpa, io, r.folder, "x");
    try testing.expectError(error.InUse, Store.open(gpa, io, r.folder, "x"));
    var other: Store = try .open(gpa, io, r.folder, "y");
    other.close(io);
    a.close(io);
    var b: Store = try .open(gpa, io, r.folder, "x");
    b.close(io);
}

test "ide session store: whatever fails in a write, the file there stays" {
    var r: Rig = try .init();
    defer r.deinit();
    const arena = r.arena.allocator();
    const bad = faulty.io();
    var s: Store = try .open(gpa, bad, r.folder, "x");
    defer s.close(bad);
    try testing.expectEqual(null, try s.read(arena, bad));
    try Store.write(gpa, bad, s.path, "the old one");
    defer faulty.fault = .none;
    for ([_]faulty.Fault{ .full, .sync, .rename, .create }) |f| {
        faulty.fault = f;
        try testing.expectError(error.CannotWrite, Store.write(gpa, bad, s.path, "the new one, which is longer"));
        try testing.expectError(error.CannotWrite, s.aside(arena, bad, "some"));
        try testing.expectEqualStrings("the old one", (try s.read(arena, bad)) orelse "");
        // nothing half written is left
        try testing.expectError(error.FileNotFound, std.Io.Dir.cwd().access(io, try arena.print("{s}.new", .{s.path}), .{}));
    }
    faulty.fault = .none;
    // the program ended in the middle of a write
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = try arena.print("{s}.new", .{s.path}), .data = "the ne" });
    try testing.expectEqualStrings("the old one", (try s.read(arena, bad)) orelse "");
    try Store.write(gpa, bad, s.path, "the new one");
    try testing.expectEqualStrings("the new one", (try s.read(arena, bad)) orelse "");
}

test "ide session store: the one written last is found, with its project" {
    var r: Rig = try .init();
    defer r.deinit();
    const arena = r.arena.allocator();
    try testing.expectEqual(null, try Store.newest(arena, io, r.folder));
    for ([_][]const u8{ "first", "second" }) |root| {
        var s: Store = try .open(gpa, io, r.folder, root);
        defer s.close(io);
        var out: std.Io.Writer.Allocating = .init(arena);
        try file.write(&out.writer, root, &.{});
        try Store.write(gpa, io, s.path, out.written());
        try io.sleep(.fromMilliseconds(30), .awake);
    }
    try testing.expectEqualStrings("second", (try Store.newest(arena, io, r.folder)) orelse "");
}
