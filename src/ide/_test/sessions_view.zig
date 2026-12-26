//! Tests: the sessions kept shown in the Sessions view, and deleted, those
//! with texts not saved only once that was answered.

const std = @import("std");
const Listing = @import("../session/Listing.zig");
const Rig = @import("../session/_test/Rig.zig");
const Store = @import("../session/Store.zig");
const popup = @import("../popup.zig");
const sessions_view = @import("../sessions_view.zig");
const view_tabs = @import("../view_tabs.zig");

const testing = std.testing;
const Fixture = Rig.Fixture;
const Io = std.Io;

/// The name of the session's file of `project`.
fn nameOf(r: *Rig, project: []const u8) ![]const u8 {
    return Io.Dir.path.basename(try r.filePath(project));
}

fn there(r: *Rig, project: []const u8) !bool {
    Io.Dir.cwd().access(testing.io, try r.filePath(project), .{}) catch return false;
    return true;
}

fn status(f: *Fixture, part: []const u8) !void {
    if (std.mem.find(u8, f.frame.status, part) != null) return;
    std.debug.print("the status bar says: {s}\n", .{f.frame.status});
    return error.TestUnexpectedResult;
}

fn run(f: *Fixture, command: []const u8, name: []const u8) !void {
    try f.frame.queue.push(command, .{ .string = name });
    for (0..3) |_| try f.step();
}

/// Leaves `p` with `a.zig` changed and not saved, and `q` with all saved.
fn leave(r: *Rig) !void {
    {
        var f: Fixture = undefined;
        try r.open(&f, "p");
        try r.show(&f, "p/a.zig");
        try f.typeText("// new\n");
        try testing.expect(try r.close(&f));
    }
    var f: Fixture = undefined;
    try r.open(&f, "q");
    try r.show(&f, "q/b.txt");
    try testing.expect(try r.close(&f));
}

test "ide sessions: the view lists what is kept, and one with nothing to lose goes at once" {
    var r: Rig = undefined;
    try r.init(testing.io);
    defer r.deinit();
    try leave(&r);
    try r.tmp.dir.createDirPath(testing.io, "o");
    var f: Fixture = undefined;
    try r.open(&f, "o");
    defer f.deinit();
    _ = try view_tabs.show(&f.frame, sessions_view.name);
    for (0..3) |_| try f.step();
    const list = &f.frame.sessions;
    try testing.expectEqual(2, list.entries.len);
    const p = list.find(try nameOf(&r, "p")) orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(try r.path("p"), p.root orelse "");
    try testing.expectEqual(1, p.texts.len);
    try testing.expectEqualStrings(try r.path("p/a.zig"), p.texts[0]);
    try testing.expect(p.precious() and !p.damaged and !p.gone and !p.aside);
    const q = try nameOf(&r, "q");
    try testing.expect(!(list.find(q) orelse return error.TestUnexpectedResult).precious());

    try f.click(.left, try r.arena.allocator().print("Delete###delete_session_{s}", .{q}));
    try f.step();
    try testing.expect(!popup.open(&f.frame));
    try status(&f, "The session is deleted");
    try testing.expect(!try there(&r, "q") and try there(&r, "p"));
    try testing.expectEqual(1, list.entries.len);
    // this window's own is written as it goes on
    try testing.expect(try r.keep(&f));
    const own = try nameOf(&r, "o");
    try run(&f, "delete_session", own);
    try status(&f, "This window has that session");
    try testing.expect(try there(&r, "o"));
    // none chosen
    try run(&f, "delete_session", "");
    try status(&f, "Choose a session");
}

test "ide sessions: one with a text not saved goes only once that is answered" {
    var r: Rig = undefined;
    try r.init(testing.io);
    defer r.deinit();
    try leave(&r);
    var f: Fixture = undefined;
    try r.open(&f, "q");
    defer f.deinit();
    const p = try nameOf(&r, "p");
    for ([_]bool{ false, true }) |yes| {
        try run(&f, "delete_session", p);
        try testing.expect(popup.open(&f.frame));
        try testing.expect(try there(&r, "p"));
        try f.popupKey(if (yes) .@"return" else .esc);
        try testing.expect(!popup.open(&f.frame));
        try testing.expectEqual(!yes, try there(&r, "p"));
    }
    try status(&f, "The session is deleted");
    try testing.expectEqual(0, try r.count(".opening"));
}

test "ide sessions: one that a window has, or wrote since the question, stays" {
    var r: Rig = undefined;
    try r.init(testing.io);
    defer r.deinit();
    try leave(&r);
    var f: Fixture = undefined;
    try r.open(&f, "q");
    defer f.deinit();
    const p = try nameOf(&r, "p");
    {
        var other: Fixture = undefined;
        try r.open(&other, "p");
        defer other.deinit();
        try run(&f, "delete_session", p);
        try f.popupKey(.@"return");
        try status(&f, "another window has that session");
        try testing.expect(try there(&r, "p"));
    }
    try run(&f, "delete_session", p);
    {
        var other: Fixture = undefined;
        try r.open(&other, "p");
        try other.typeText("// more\n");
        try testing.expect(try r.close(&other));
    }
    try f.popupKey(.@"return");
    try status(&f, "written again meanwhile");
    try testing.expect(try there(&r, "p"));
}

test "ide sessions: a damaged one, one kept aside, and one whose folder is gone" {
    var r: Rig = undefined;
    try r.init(testing.io);
    defer r.deinit();
    const arena = r.arena.allocator();
    try leave(&r);
    // a session with a byte of the text changed, opened: what it was stays aside
    const bytes = try r.bytes("p");
    const at = std.mem.find(u8, bytes, "// new") orelse return error.TestUnexpectedResult;
    bytes[at] = '?';
    try Io.Dir.cwd().writeFile(testing.io, .{ .sub_path = try r.filePath("p"), .data = bytes });
    const damaged = try Listing.entryOf(arena, testing.io, r.sessions, try nameOf(&r, "p")) orelse return error.TestUnexpectedResult;
    try testing.expect(damaged.damaged and damaged.precious());
    {
        var f: Fixture = undefined;
        try r.open(&f, "p");
        f.deinit();
    }
    try testing.expectEqual(1, try r.count(Store.unread_ending));
    try r.tmp.dir.deleteTree(testing.io, "q");
    try Io.Dir.cwd().writeFile(testing.io, .{ .sub_path = try Io.Dir.path.join(arena, &.{ r.sessions, "other.riptide_session" }), .data = "not one\n" });

    var list: Listing = .init(testing.allocator);
    defer list.deinit();
    try list.read(testing.io, r.sessions);
    try testing.expectEqual(4, list.entries.len);
    try testing.expect((list.find(try nameOf(&r, "q")) orelse return error.TestUnexpectedResult).gone);
    const other = list.find("other.riptide_session") orelse return error.TestUnexpectedResult;
    try testing.expect(other.root == null and other.precious());
    for (list.entries) |*e| if (e.aside) {
        try testing.expect(e.precious());
        try testing.expectError(error.Changed, Listing.delete(testing.allocator, testing.io, r.sessions, e.name, e.hash +% 1));
        try Listing.delete(testing.allocator, testing.io, r.sessions, e.name, e.hash);
    };
    try testing.expectEqual(0, try r.count(Store.unread_ending));
    // no folder at all
    try list.read(testing.io, try r.path("none"));
    try testing.expectEqual(0, list.entries.len);
}

test "ide sessions: how long ago" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const minute = std.time.ns_per_min;
    for ([_]struct { i96, []const u8 }{ .{ -5, "just now" }, .{ 59 * std.time.ns_per_s, "just now" }, .{ minute, "1 minute ago" }, .{ 59 * minute, "59 minutes ago" }, .{ 60 * minute, "1 hour ago" }, .{ 47 * 60 * minute, "1 day ago" }, .{ 90 * 24 * 60 * minute, "3 months ago" }, .{ 800 * 24 * 60 * minute, "2 years ago" } }) |c| {
        try testing.expectEqualStrings(c[1], try sessions_view.ago(arena, c[0]));
    }
}
