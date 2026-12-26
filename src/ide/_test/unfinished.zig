//! Tests: a save that did not end comes back at the next start as a text
//! not saved, with a session or without one, and nothing is written over.

const std = @import("std");
const disk = @import("../../saving/_test/disk.zig");
const unfinished = @import("../unfinished.zig");
const Rig = @import("../session/_test/Rig.zig");
const Saver = @import("../../saving/Saver.zig");

const testing = std.testing;
const gpa = testing.allocator;
const io = testing.io;
const Fixture = Rig.Fixture;

const old = "fn a() void {\n    b();\n    b();\n}\n";
const typed = "// new\n" ++ old;

fn open(r: *Rig, f: *Fixture) !void {
    r.saving = try r.path("saving");
    try r.open(f, "p");
}

fn copies(r: *Rig) !usize {
    const saver: Saver = .{ .folder = try r.path("saving") };
    return (try saver.found(r.arena.allocator(), io)).len;
}

/// Cuts a save of `text` off in the middle of the file `sub`.
fn cut(r: *Rig, sub: []const u8, text: []const u8) !void {
    defer disk.heal();
    // the copy is made, written twice and flushed, and the file made longer
    const longer = text.len > (try fileOf(r, sub)).len;
    disk.fail(if (longer) 5 else 4, true);
    const saver: Saver = .{ .folder = try r.path("saving") };
    try r.tmp.dir.createDirPath(io, "saving");
    try testing.expectError(error.CutShort, saver.save(gpa, disk.io(), try r.path(sub), text));
    try testing.expectEqual(@as(usize, 1), try copies(r));
}

fn fileOf(r: *Rig, sub: []const u8) ![]const u8 {
    return r.tmp.dir.readFileAlloc(io, sub, r.arena.allocator(), .unlimited);
}

test "ide unfinished: a cut save comes back, not saved, until it is saved" {
    var r: Rig = undefined;
    try r.init(io);
    defer r.deinit();
    try cut(&r, "p/a.zig", typed);
    const left = try fileOf(&r, "p/a.zig");
    try testing.expect(!std.mem.eql(u8, left, old) and !std.mem.eql(u8, left, typed));
    // twice, as the program ends again before anything is done
    for (0..2) |_| {
        var f: Fixture = undefined;
        try open(&r, &f);
        defer f.deinit();
        try testing.expectEqualStrings(typed, try r.textOf(&f, "p/a.zig"));
        const d = f.frame.documents.find(try r.path("p/a.zig")) orelse return error.TestUnexpectedResult;
        try testing.expect(d.buf.isModified() and f.frame.disk_asked == null);
        try testing.expect(std.mem.find(u8, f.frame.status, "did not end") != null);
        try testing.expectEqualStrings(left, try fileOf(&r, "p/a.zig"));
        try testing.expectEqual(@as(usize, 1), try copies(&r));
    }
    var f: Fixture = undefined;
    try open(&r, &f);
    defer f.deinit();
    const d = f.frame.documents.find(try r.path("p/a.zig")) orelse return error.TestUnexpectedResult;
    try f.frame.documents.save(io, d);
    try testing.expectEqualStrings(typed, try fileOf(&r, "p/a.zig"));
    try testing.expectEqual(@as(usize, 0), try copies(&r));
}

test "ide unfinished: given up, it does not come again; kept in the session, the copy goes" {
    var r: Rig = undefined;
    try r.init(io);
    defer r.deinit();
    try cut(&r, "p/a.zig", typed);
    {
        var f: Fixture = undefined;
        try open(&r, &f);
        const d = f.frame.documents.find(try r.path("p/a.zig")) orelse return error.TestUnexpectedResult;
        try f.frame.documents.discard(io, d);
        f.deinit();
        try testing.expectEqual(@as(usize, 0), try copies(&r));
    }
    try r.put("p/a.zig", old);
    try cut(&r, "p/a.zig", typed);
    {
        var f: Fixture = undefined;
        try open(&r, &f);
        f.frame.session.closed = try r.keep(&f);
        try testing.expect(f.frame.session.closed);
        try unfinished.forget(&f.frame);
        f.deinit();
        try testing.expectEqual(@as(usize, 0), try copies(&r));
    }
    var f: Fixture = undefined;
    try open(&r, &f);
    defer f.deinit();
    try testing.expectEqualStrings(typed, try r.textOf(&f, "p/a.zig"));
}

test "ide unfinished: beside a session, the later text is on top" {
    var r: Rig = undefined;
    try r.init(io);
    defer r.deinit();
    for ([_]bool{ true, false }) |copy_later| {
        try r.put("p/a.zig", old);
        if (!copy_later) try cut(&r, "p/a.zig", typed);
        try io.sleep(.fromMilliseconds(30), .awake);
        {
            // a session with another text not saved
            var f: Fixture = undefined;
            try r.open(&f, "p");
            try r.show(&f, "p/a.zig");
            const d = f.frame.documents.find(try r.path("p/a.zig")) orelse return error.TestUnexpectedResult;
            try f.frame.documents.putText(d, "of the session\n");
            try testing.expect(try r.close(&f));
        }
        try io.sleep(.fromMilliseconds(30), .awake);
        if (copy_later) try cut(&r, "p/a.zig", typed);
        var f: Fixture = undefined;
        try open(&r, &f);
        defer f.deinit();
        const d = f.frame.documents.find(try r.path("p/a.zig")) orelse return error.TestUnexpectedResult;
        try testing.expect(d.buf.isModified() and f.frame.disk_asked == null);
        try testing.expectEqualStrings(if (copy_later) typed else "of the session\n", try r.textOf(&f, "p/a.zig"));
        if (copy_later) {
            try testing.expect(try d.buf.undo());
            try testing.expectEqualStrings("of the session\n", try r.textOf(&f, "p/a.zig"));
        }
        try f.frame.documents.discard(io, d);
        try testing.expectEqual(@as(usize, 0), try copies(&r));
        _ = try r.keep(&f);
    }
}

test "ide unfinished: a project's settings are finished before they are read" {
    var r: Rig = undefined;
    try r.init(io);
    defer r.deinit();
    const name = @import("../../project/__root__.zig").Settings.file_name;
    const sub = try r.arena.allocator().print("p/{s}", .{name});
    try r.put(sub, "format_on_save: 0\n");
    try cut(&r, sub, "format_on_save: 1\n");
    var f: Fixture = undefined;
    try f.initUser(gpa, null);
    defer f.deinit();
    f.frame.bind(io);
    f.frame.keepCopiesIn(try r.path("saving"));
    try f.frame.projects.open(io, try r.path("p"));
    const p = f.frame.projects.current orelse return error.TestUnexpectedResult;
    try testing.expect(p.settings.format_on_save);
    try testing.expectEqualStrings("format_on_save: 1\n", try fileOf(&r, sub));
    try testing.expectEqual(@as(usize, 0), try copies(&r));
}
