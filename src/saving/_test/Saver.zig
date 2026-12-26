//! Tests: a save that fails, or is cut off, at any step leaves the file as
//! it was, as it is to be, or with a whole copy of its text; and the file
//! stays the one it was.

const std = @import("std");
const sysinfo = @import("builtin");
const win32 = @import("rstd").win32.everything;
const disk = @import("disk.zig");
const Saver = @import("../Saver.zig");

const testing = std.testing;
const gpa = testing.allocator;
const io = testing.io;
const Io = std.Io;

const Rig = struct {
    tmp: testing.TmpDir,
    arena: std.heap.ArenaAllocator,
    dir: []const u8 = "",
    saver: Saver = .{},

    fn init(r: *Rig) !void {
        r.* = .{ .tmp = testing.tmpDir(.{ .iterate = true }), .arena = .init(gpa) };
        r.dir = try r.tmp.dir.realPathFileAlloc(io, ".", r.arena.allocator());
        try r.tmp.dir.createDirPath(io, "copies");
        r.saver.folder = try r.path("copies");
    }

    fn deinit(r: *Rig) void {
        r.arena.deinit();
        r.tmp.cleanup();
    }

    fn path(r: *Rig, sub: []const u8) ![]const u8 {
        return Io.Dir.path.join(r.arena.allocator(), &.{ r.dir, sub });
    }

    fn put(r: *Rig, sub: []const u8, text: []const u8) ![]const u8 {
        try r.tmp.dir.writeFile(io, .{ .sub_path = sub, .data = text });
        return r.path(sub);
    }

    /// Null for no file.
    fn read(r: *Rig, sub: []const u8) !?[]const u8 {
        return r.tmp.dir.readFileAlloc(io, sub, r.arena.allocator(), .unlimited) catch |err| switch (err) {
            error.FileNotFound => null,
            else => err,
        };
    }

    /// The files that are copies, in either place.
    fn copies(r: *Rig) !usize {
        var n: usize = 0;
        for ([_][]const u8{ ".", "copies" }) |sub| {
            var d = try r.tmp.dir.openDir(io, sub, .{ .iterate = true });
            defer d.close(io);
            var it = d.iterate();
            while (try it.next(io)) |e| n += @intFromBool(std.mem.endsWith(u8, e.name, Saver.ending));
        }
        return n;
    }

    fn clear(r: *Rig) !void {
        disk.heal();
        try r.saver.forget(gpa, io, try r.path("a.txt"));
        try testing.expectEqual(@as(usize, 0), try r.copies());
        r.tmp.dir.deleteFile(io, "a.txt") catch {};
    }
};

const Case = struct { old: ?[]const u8, new: []const u8 };
const cases = [_]Case{
    .{ .old = "the old text\n", .new = "a new text that is longer than the old one\n" },
    .{ .old = "the old text, which is the longer of the two\n", .new = "the new\n" },
    .{ .old = "same length", .new = "SAME LENGTH" },
    .{ .old = "some", .new = "" },
    .{ .old = "", .new = "some" },
    .{ .old = null, .new = "a new file\n" },
};

fn same(a: ?[]const u8, b: ?[]const u8) bool {
    const x = a orelse return b == null;
    return std.mem.eql(u8, x, b orelse return false);
}

test "saver: cut off at any step, the file or a copy has a whole text" {
    var r: Rig = undefined;
    try r.init();
    defer r.deinit();
    defer disk.heal();
    const bad = disk.io();
    for (cases) |c| {
        var at: usize = 0;
        var mixed: usize = 0;
        while (true) : (at += 1) {
            const path = if (c.old) |o| try r.put("a.txt", o) else try r.path("a.txt");
            disk.fail(at, true);
            const saved = r.saver.save(gpa, bad, path, c.new);
            const reached = disk.count > at;
            disk.heal();
            const now = try r.read("a.txt");
            const left = try r.saver.found(r.arena.allocator(), io);
            for (left) |f| {
                try testing.expectEqualStrings(path, f.path);
                try testing.expectEqualStrings(c.new, f.bytes);
            }
            // one not there before is there empty when its copy is not
            const whole = same(now, c.old) or same(now, c.new) or (c.old == null and same(now, ""));
            if (!whole) {
                mixed += 1;
                try testing.expectEqual(@as(usize, 1), left.len);
            }
            if (saved) |_| try testing.expect(same(now, c.new)) else |_| {}
            if (!reached) {
                try saved;
                try testing.expectEqual(@as(usize, 0), left.len);
                break;
            }
            // the next start ends it where it had begun
            try r.saver.finish(gpa, io, path);
            if (left.len != 0) try testing.expect(same(try r.read("a.txt"), c.new));
            try r.clear();
        }
        try testing.expect(at > 5);
        if (c.new.len > 1 and c.old != null) try testing.expect(mixed != 0);
        try r.clear();
    }
}

test "saver: one step that fails leaves the old text, or says that it did not" {
    var r: Rig = undefined;
    try r.init();
    defer r.deinit();
    defer disk.heal();
    const bad = disk.io();
    for (cases) |c| {
        var at: usize = 0;
        while (true) : (at += 1) {
            const path = if (c.old) |o| try r.put("a.txt", o) else try r.path("a.txt");
            const before = Io.Dir.cwd().statFile(io, path, .{}) catch null;
            disk.fail(at, false);
            const saved = r.saver.save(gpa, bad, path, c.new);
            const reached = disk.count > at;
            disk.heal();
            const now = try r.read("a.txt");
            if (saved) |_| {
                try testing.expect(same(now, c.new));
            } else |err| switch (err) {
                error.NoCopy, error.CannotWrite => {
                    try testing.expect(same(now, c.old));
                    if (before) |b| try testing.expectEqual(b.mtime.nanoseconds, (try Io.Dir.cwd().statFile(io, path, .{})).mtime.nanoseconds);
                },
                error.CutShort, error.NotOnDisk => {
                    const left = try r.saver.found(r.arena.allocator(), io);
                    try testing.expectEqual(@as(usize, 1), left.len);
                    try testing.expectEqualStrings(c.new, left[0].bytes);
                },
                error.OutOfMemory => return err,
            }
            if (!reached) break;
            // and the next save goes through, and leaves nothing
            try r.saver.save(gpa, io, path, "last");
            try testing.expectEqualStrings("last", (try r.read("a.txt")) orelse "");
            try r.clear();
        }
        try r.clear();
    }
}

test "saver: a copy of an earlier save stays until a later one is whole" {
    var r: Rig = undefined;
    try r.init();
    defer r.deinit();
    defer disk.heal();
    const bad = disk.io();
    const path = try r.put("a.txt", "the old text");
    // the copy's create, its two writes and its sync, then the file's write
    disk.fail(4, true);
    try testing.expectError(error.CutShort, r.saver.save(gpa, bad, path, "THE FIRST ON"));
    try testing.expect(!same(try r.read("a.txt"), "the old text"));
    disk.fail(2, true);
    try testing.expectError(error.NoCopy, r.saver.save(gpa, bad, path, "the second one"));
    disk.heal();
    const left = try r.saver.found(r.arena.allocator(), io);
    try testing.expectEqual(@as(usize, 1), left.len);
    try testing.expectEqualStrings("THE FIRST ON", left[0].bytes);
    try testing.expectEqual(@as(usize, 1), try r.copies());
}

test "saver: without a folder the copy is beside the file" {
    var r: Rig = undefined;
    try r.init();
    defer r.deinit();
    defer disk.heal();
    const path = try r.put("a.txt", "the old text");
    // a file where the folder is to be
    for ([_]?[]const u8{ null, try r.put("no folder", "") }) |folder| {
        const saver: Saver = .{ .folder = folder };
        disk.fail(if (folder == null) 4 else 5, true);
        try testing.expectError(error.CutShort, saver.save(gpa, disk.io(), path, "THE NEW TEXT"));
        disk.heal();
        const copy = (try r.read("a.txt" ++ Saver.ending)) orelse return error.TestUnexpectedResult;
        try testing.expect(std.mem.startsWith(u8, copy, "THE NEW TEXT\n"));
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const c = (try Saver.beside(arena.allocator(), io, path)) orelse return error.TestUnexpectedResult;
        try testing.expectEqualStrings("THE NEW TEXT", c.bytes);
        try testing.expectEqualStrings(path, c.path);
        try saver.finish(gpa, io, path);
        try testing.expectEqualStrings("THE NEW TEXT", (try r.read("a.txt")) orelse "");
        try testing.expectEqual(@as(usize, 0), try r.copies());
        _ = try r.put("a.txt", "the old text");
    }
}

test "saver: settings written by hand since are not written over" {
    var r: Rig = undefined;
    try r.init();
    defer r.deinit();
    defer disk.heal();
    const path = try r.put("a.txt", "the old text");
    disk.fail(4, true);
    try testing.expectError(error.CutShort, r.saver.save(gpa, disk.io(), path, "THE NEW TEXT"));
    disk.heal();
    _ = try r.put("a.txt", "by hand");
    const f = try r.tmp.dir.openFile(io, "a.txt", .{ .mode = .read_write });
    const now = (try f.stat(io)).mtime.nanoseconds;
    try f.setTimestamps(io, .{ .modify_timestamp = .{ .new = .{ .nanoseconds = now + std.time.ns_per_min } } });
    f.close(io);
    try r.saver.finish(gpa, io, path);
    try testing.expectEqualStrings("by hand", (try r.read("a.txt")) orelse "");
    try testing.expectEqual(@as(usize, 0), try r.copies());
}

test "saver: the file stays the one it was" {
    if (sysinfo.target.os.tag != .windows) return error.SkipZigTest;
    var r: Rig = undefined;
    try r.init();
    defer r.deinit();
    const arena = r.arena.allocator();
    const path = try r.put("a.txt", "the old text");
    try r.tmp.dir.writeFile(io, .{ .sub_path = "a.txt:side", .data = "a stream" });
    const path_w = try std.unicode.utf8ToUtf16LeAllocZ(arena, path);
    try testing.expect(win32.CreateHardLinkW(try std.unicode.utf8ToUtf16LeAllocZ(arena, try r.path("other.txt")), path_w, null) != 0);
    try testing.expect(win32.SetFileAttributesW(path_w, .{ .FILE_ATTRIBUTE_HIDDEN = 1, .FILE_ATTRIBUTE_NOT_CONTENT_INDEXED = 1 }) != 0);
    const before = try dataOf(path_w);
    const inode = (try r.tmp.dir.statFile(io, "a.txt", .{})).inode;
    try io.sleep(.fromMilliseconds(20), .awake);
    // open elsewhere, by one that does not let it be deleted or renamed
    const other = win32.CreateFileW(path_w, .{ .FILE_READ_DATA = 1 }, .{ .READ = 1, .WRITE = 1 }, null, .OPEN_EXISTING, .{}, null);
    try testing.expect(other != win32.INVALID_HANDLE_VALUE);
    defer _ = win32.CloseHandle(other);
    for ([_][]const u8{ "a new text, longer than the old", "short" }) |text| {
        try r.saver.save(gpa, io, path, text);
        try testing.expectEqualStrings(text, (try r.read("a.txt")) orelse "");
        try testing.expectEqualStrings(text, (try r.read("other.txt")) orelse "");
        try testing.expectEqualStrings("a stream", (try r.read("a.txt:side")) orelse "");
        try testing.expectEqual(inode, (try r.tmp.dir.statFile(io, "a.txt", .{})).inode);
        const after = try dataOf(path_w);
        try testing.expect(after.dwFileAttributes & 2 != 0 and after.dwFileAttributes & 0x2000 != 0);
        try testing.expectEqual(before.ftCreationTime, after.ftCreationTime);
        try testing.expect(!std.meta.eql(before.ftLastWriteTime, after.ftLastWriteTime));
    }
    try testing.expectEqual(@as(usize, 0), try r.copies());
}

fn dataOf(path: [:0]const u16) !win32.WIN32_FILE_ATTRIBUTE_DATA {
    var data: win32.WIN32_FILE_ATTRIBUTE_DATA = undefined;
    if (win32.GetFileAttributesExW(path, win32.GetFileExInfoStandard, &data) == 0) return error.TestUnexpectedResult;
    return data;
}

test "saver: a symbolic link's file is written, and the link stays" {
    var r: Rig = undefined;
    try r.init();
    defer r.deinit();
    _ = try r.put("a.txt", "the old text");
    r.tmp.dir.symLink(io, "a.txt", "link.txt", .{}) catch return error.SkipZigTest;
    try r.saver.save(gpa, io, try r.path("link.txt"), "the new text");
    try testing.expectEqualStrings("the new text", (try r.read("a.txt")) orelse "");
    try testing.expectEqual(.sym_link, (try r.tmp.dir.statFile(io, "link.txt", .{ .follow_symlinks = false })).kind);
}

test "saver: one that is not to be written stays, and no copy" {
    if (sysinfo.target.os.tag != .windows) return error.SkipZigTest;
    var r: Rig = undefined;
    try r.init();
    defer r.deinit();
    const path = try r.put("a.txt", "the old text");
    const path_w = try std.unicode.utf8ToUtf16LeAllocZ(r.arena.allocator(), path);
    try testing.expect(win32.SetFileAttributesW(path_w, .{ .FILE_ATTRIBUTE_READONLY = 1 }) != 0);
    try testing.expectError(error.CannotWrite, r.saver.save(gpa, io, path, "new"));
    try testing.expect(win32.SetFileAttributesW(path_w, .{ .FILE_ATTRIBUTE_NORMAL = 1 }) != 0);
    {
        // open elsewhere, by one that lets no other write
        const other = win32.CreateFileW(path_w, .{ .FILE_READ_DATA = 1 }, .{ .READ = 1 }, null, .OPEN_EXISTING, .{}, null);
        defer _ = win32.CloseHandle(other);
        try testing.expectError(error.CannotWrite, r.saver.save(gpa, io, path, "new"));
    }
    try testing.expectError(error.CannotWrite, r.saver.save(gpa, io, r.dir, "new"));
    try testing.expectError(error.CannotWrite, r.saver.save(gpa, io, try r.path("none/a.txt"), "new"));
    try testing.expectEqualStrings("the old text", (try r.read("a.txt")) orelse "");
    try testing.expectEqual(@as(usize, 0), try r.copies());
}
