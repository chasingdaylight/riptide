//! Tests: undo goes on over a close (#772), in texts and in the designer;
//! and a tree that cannot be read, or gives another text, costs the steps
//! alone and never the text.

const std = @import("std");
const file = @import("../file.zig");
const form_files = @import("../../../code/files.zig");
const trees = @import("../trees.zig");
const Rig = @import("Rig.zig");
const Session = @import("../Session.zig");

const testing = std.testing;
const Fixture = Rig.Fixture;

fn run(f: *Fixture, name: []const u8) !void {
    const t = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try f.frame.queue.push(name, .{ .tab = t.id });
    for (0..2) |_| try f.step();
}

/// Types `what` in `b.txt` as a step of its own.
fn typeStep(r: *Rig, f: *Fixture, what: []const u8) !void {
    try f.typeText(what);
    for (0..2) |_| try f.step();
    const d = f.frame.documents.find(try r.path("p/b.txt")) orelse return error.TestUnexpectedResult;
    d.buf.closeStep();
}

/// A window on `p` with two steps in `b.txt`, the first saved, closed.
fn leave(r: *Rig) !void {
    var f: Fixture = undefined;
    try r.open(&f, "p");
    try r.show(&f, "p/b.txt");
    try typeStep(r, &f, "A");
    try run(&f, "save");
    try typeStep(r, &f, "B");
    try testing.expect(try r.close(&f));
}

/// Writes the session's file of `p` again with `bytes` in the part `name`.
fn change(r: *Rig, kind: file.Kind, name: []const u8, bytes: []const u8) !void {
    const arena = r.arena.allocator();
    const got = try file.read(arena, try r.bytes("p"));
    const parts = try arena.dupe(file.Part, got.parts);
    var n: usize = 0;
    for (parts) |*p| if (p.kind == kind and std.mem.eql(u8, p.name, name)) {
        p.bytes = bytes;
        n += 1;
    };
    try testing.expectEqual(1, n);
    var out: std.Io.Writer.Allocating = .init(arena);
    try file.write(&out.writer, got.root, parts);
    try std.Io.Dir.cwd().writeFile(testing.io, .{ .sub_path = try r.filePath("p"), .data = out.written() });
}

fn undoName(r: *Rig, sub: []const u8) ![]const u8 {
    return std.mem.concat(r.arena.allocator(), u8, &.{ "undo ", try r.path(sub) });
}

fn expectText(r: *Rig, f: *Fixture, what: []const u8) !void {
    try testing.expectEqualStrings(what, try r.textOf(f, "p/b.txt"));
}

const lines = "one\ntwo\nthree\n";

test "ide session trees: undo and redo go on over a close, past a save" {
    var r: Rig = undefined;
    try r.init(testing.io);
    defer r.deinit();
    try leave(&r);
    // a second close gives the same
    for (0..2) |_| {
        var f: Fixture = undefined;
        try r.open(&f, "p");
        try testing.expectEqual(0, try r.count(".unread"));
        try expectText(&r, &f, "AB" ++ lines);
        const d = f.frame.documents.find(try r.path("p/b.txt")) orelse return error.TestUnexpectedResult;
        try testing.expect(d.buf.isModified());
        try run(&f, "undo");
        try expectText(&r, &f, "A" ++ lines);
        try testing.expect(!d.buf.isModified());
        try run(&f, "undo");
        try expectText(&r, &f, lines);
        try testing.expect(d.buf.isModified());
        for (0..2) |_| try run(&f, "redo");
        try expectText(&r, &f, "AB" ++ lines);
        try testing.expect(try r.close(&f));
    }
}

test "ide session trees: one that is damaged or gives another text leaves the text" {
    const spoiled = [_][]const u8{ "no zon {", ".{ .text = .{ .original = \"else\", .pieces = .{ .{ .len = 4 } } } }", ".{ .text = .{ .pieces = .{ .{ .len = 9 } } } }" };
    for (spoiled) |bytes| {
        var r: Rig = undefined;
        try r.init(testing.io);
        defer r.deinit();
        try leave(&r);
        try change(&r, .part, try undoName(&r, "p/b.txt"), bytes);
        var f: Fixture = undefined;
        try r.open(&f, "p");
        defer f.deinit();
        try expectText(&r, &f, "AB" ++ lines);
        try testing.expectEqual(1, try r.count(".unread"));
        try testing.expect(std.mem.find(u8, f.frame.status, "Not reopened: undo ") != null);
        // the text as one step over the file
        try run(&f, "undo");
        try expectText(&r, &f, "A" ++ lines);
    }
}

test "ide session trees: a damaged text is taken from its tree" {
    var r: Rig = undefined;
    try r.init(testing.io);
    defer r.deinit();
    try leave(&r);
    const bad = try r.bytes("p");
    // the text's part comes first
    bad[(std.mem.find(u8, bad, "AB" ++ lines) orelse return error.TestUnexpectedResult)] = 'x';
    try std.Io.Dir.cwd().writeFile(testing.io, .{ .sub_path = try r.filePath("p"), .data = bad });
    var f: Fixture = undefined;
    try r.open(&f, "p");
    defer f.deinit();
    try expectText(&r, &f, "AB" ++ lines);
    try testing.expectEqual(1, try r.count(".unread"));
}

test "ide session trees: a file saved, then written by another program or gone" {
    var r: Rig = undefined;
    try r.init(testing.io);
    defer r.deinit();
    for ([_]bool{ true, false }) |there| {
        try r.put("p/b.txt", lines);
        {
            var f: Fixture = undefined;
            try r.open(&f, "p");
            try r.show(&f, "p/b.txt");
            try typeStep(&r, &f, "A");
            try run(&f, "save");
            try testing.expect(try r.close(&f));
        }
        if (there) try r.put("p/b.txt", "other\n") else try r.tmp.dir.deleteFile(testing.io, "p/b.txt");
        var f: Fixture = undefined;
        try r.open(&f, "p");
        try testing.expectEqual(0, try r.count(".unread"));
        if (there) {
            try expectText(&r, &f, "other\n");
            const d = f.frame.documents.find(try r.path("p/b.txt")) orelse return error.TestUnexpectedResult;
            try testing.expect(!d.buf.isModified());
            // what it had is a step before
            try run(&f, "undo");
            try expectText(&r, &f, "A" ++ lines);
            try testing.expect(d.buf.isModified());
            try run(&f, "redo");
        } else try testing.expectEqual(null, f.frame.documents.find(try r.path("p/b.txt")));
        try testing.expect(try r.close(&f));
    }
}

test "ide session trees: past the limit the text goes without" {
    var r: Rig = undefined;
    try r.init(testing.io);
    defer r.deinit();
    try leave(&r);
    var f: Fixture = undefined;
    try r.open(&f, "p");
    defer f.deinit();
    const arena = r.arena.allocator();
    try testing.expectEqual(1, (try trees.take(arena, &f.frame, trees.max_bytes)).documents.len);
    try testing.expectEqual(0, (try trees.take(arena, &f.frame, 10)).documents.len);
}

test "ide session trees: the designer's steps, with the files of the form" {
    var r: Rig = undefined;
    try r.init(testing.io);
    defer r.deinit();
    const arena = r.arena.allocator();
    for ([_][]const u8{ "p/s.form.zig", "p/s.form.c" }) |name| {
        const where = try form_files.paths(arena, name);
        const fresh = try form_files.new(arena, &where);
        for (where.paths, fresh.texts) |p, t| if (p.len != 0) try r.put(p, t);
        {
            var f: Fixture = undefined;
            try r.open(&f, "p");
            try r.show(&f, name);
            const e = f.frame.designs.find(try r.path(name)) orelse return error.TestUnexpectedResult;
            const d = e.design() orelse return error.TestUnexpectedResult;
            for (1..3) |n| {
                _ = try d.session.add(.label, @intCast(40 * n), 20);
                for (0..2) |_| try f.step();
            }
            try testing.expect(try r.close(&f));
        }
        var f: Fixture = undefined;
        try r.open(&f, "p");
        defer f.deinit();
        try testing.expectEqual(0, try r.count(".unread"));
        const e = f.frame.designs.find(try r.path(name)) orelse return error.TestUnexpectedResult;
        const d = e.design() orelse return error.TestUnexpectedResult;
        for ([_]usize{ 2, 1, 0 }) |n| {
            try testing.expectEqual(n, d.session.controls.items.len);
            try testing.expectEqual(n != 0, d.dirty());
            if (n != 0) try run(&f, "undo");
        }
        for (0..2) |_| try run(&f, "redo");
        try testing.expectEqual(2, d.session.controls.items.len);
        // for the next one alone
        try f.frame.queue.push("save", .{ .tab = f.frame.last_design_tab });
        try f.frame.queue.push("close_tab", .{ .tab = f.frame.last_design_tab });
        for (0..3) |_| try f.step();
        try testing.expect(try Session.keep(&f.frame));
    }
}
