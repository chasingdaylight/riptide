//! Tests: a window closed and opened again (#772): the files, cursors,
//! folds and texts not saved are there, whatever happened to the session's
//! file or to theirs in between; and no text is lost on the way.

const std = @import("std");
const faulty = @import("faulty.zig");
const file = @import("../file.zig");
const settled = @import("../../saved/settled.zig");
const Fake = @import("../../agents/_test/fake_endpoint.zig");
const text_view = @import("../../text_view.zig");
const unsaved = @import("../../unsaved.zig");
const panels = @import("../../../ui/__root__.zig").panels;
const Rig = @import("Rig.zig");
const Session = @import("../Session.zig");

const testing = std.testing;
const Fixture = Rig.Fixture;

fn tabOf(f: *Fixture, path: []const u8) ?*panels.Tab {
    var it: ?*panels.Panel = f.frame.tree.root;
    while (it) |p| : (it = p.nextPre(f.frame.tree.root)) for (p.tabs.items) |t| if (std.mem.eql(u8, t.expr, path)) return t;
    return null;
}

fn status(f: *Fixture, part: []const u8) !void {
    if (std.mem.find(u8, f.frame.status, part) != null) return;
    std.debug.print("the status bar says: {s}\n", .{f.frame.status});
    return error.TestUnexpectedResult;
}

/// A window on `p` with `a.zig` changed and not saved, `b.txt` beside it,
/// closed.
fn leave(r: *Rig) !void {
    var f: Fixture = undefined;
    try r.open(&f, "p");
    try r.show(&f, "p/b.txt");
    try r.show(&f, "p/a.zig");
    try f.typeText("// new\n");
    try testing.expect(try r.close(&f));
}
const changed = "// new\nfn a() void {\n    b();\n    b();\n}\n";

test "ide session: a window opens again as it was closed" {
    var r: Rig = undefined;
    try r.init(testing.io);
    defer r.deinit();
    {
        var f: Fixture = undefined;
        try r.open(&f, "p");
        try r.show(&f, "p/b.txt");
        const b = f.frame.documents.find(try r.path("p/b.txt")) orelse return error.TestUnexpectedResult;
        try b.buf.setSelections(&.{ .{ .cursor = 5, .mark = 4 }, .at(9) }, 1);
        try r.show(&f, "p/a.zig");
        try f.typeText("// new\n");
        const tab = tabOf(&f, try r.path("p/a.zig")) orelse return error.TestUnexpectedResult;
        const st = try f.frame.panel_frame.states.get(text_view.TabState, tab.id);
        st.ed.closed.toggle(1);
        st.ed.scroll.x.idx = 3;
        for (0..2) |_| try f.step();
        try testing.expectEqualSlices(u64, &.{1}, st.ed.closed.items());
        try testing.expect(try r.close(&f));
    }
    var f: Fixture = undefined;
    // the project used last
    try r.open(&f, null);
    defer f.deinit();
    const p = f.frame.projects.current orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(try r.path("p"), p.root);
    try testing.expectEqualStrings(changed, try r.textOf(&f, "p/a.zig"));
    const a = f.frame.documents.find(try r.path("p/a.zig")) orelse return error.TestUnexpectedResult;
    try testing.expect(a.buf.isModified());
    try testing.expectEqual(@as(u64, 7), a.buf.primarySelection().cursor);
    const tab = tabOf(&f, a.path) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(tab, tab.panel.selected_tab);
    const st = try f.frame.panel_frame.states.get(text_view.TabState, tab.id);
    try testing.expectEqualSlices(u64, &.{1}, st.ed.closed.items());
    // undo goes back to the file's text
    try testing.expect(try a.buf.undo());
    try testing.expect(!a.buf.isModified());
    // the other is read once it is shown, its cursors where they were
    try testing.expect(f.frame.documents.find(try r.path("p/b.txt")) == null);
    try r.show(&f, "p/b.txt");
    const b = f.frame.documents.find(try r.path("p/b.txt")) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(@as(usize, 2), b.buf.selections.items.len);
    try testing.expectEqual(@as(u64, 9), b.buf.primarySelection().cursor);
    try testing.expectEqual(@as(usize, 0), try r.count(".unread"));
}

test "ide session: files that changed meanwhile, or are gone" {
    var r: Rig = undefined;
    try r.init(testing.io);
    defer r.deinit();
    try leave(&r);
    // another program wrote both
    try r.put("p/a.zig", "const other = 1;\n");
    try r.put("p/b.txt", "four\n");
    {
        var f: Fixture = undefined;
        try r.open(&f, "p");
        try testing.expectEqualStrings(changed, try r.textOf(&f, "p/a.zig"));
        const a = f.frame.documents.find(try r.path("p/a.zig")) orelse return error.TestUnexpectedResult;
        try testing.expectEqual(a, f.frame.disk_asked);
        try f.click(.left, "No###popup_no");
        try testing.expectEqualStrings(changed, try r.textOf(&f, "p/a.zig"));
        try r.show(&f, "p/b.txt");
        try testing.expectEqualStrings("four\n", try r.textOf(&f, "p/b.txt"));
        try testing.expect(try r.close(&f));
    }
    try r.tmp.dir.deleteTree(testing.io, "p");
    try r.tmp.dir.createDirPath(testing.io, "p");
    {
        var f: Fixture = undefined;
        try r.open(&f, "p");
        try testing.expectEqualStrings(changed, try r.textOf(&f, "p/a.zig"));
        try testing.expect(try r.close(&f));
    }
    // the project's folder too
    try r.tmp.dir.deleteTree(testing.io, "p");
    var f: Fixture = undefined;
    try r.open(&f, null);
    defer f.deinit();
    try testing.expectEqualStrings(changed, try r.textOf(&f, "p/a.zig"));
}

test "ide session: a damaged file gives what it has, and stays aside" {
    var r: Rig = undefined;
    try r.init(testing.io);
    defer r.deinit();
    try leave(&r);
    const good = try r.bytes("p");
    const spoils = [_]struct { find: []const u8, text: bool }{ .{ .find = ".panels", .text = true }, .{ .find = "// new", .text = false } };
    for (spoils, 1..) |s, n| {
        const bad = try r.arena.allocator().dupe(u8, good);
        bad[(std.mem.find(u8, bad, s.find) orelse return error.TestUnexpectedResult) + 1] ^= 1;
        try std.Io.Dir.cwd().writeFile(testing.io, .{ .sub_path = try r.filePath("p"), .data = bad });
        var f: Fixture = undefined;
        try r.open(&f, "p");
        defer f.deinit();
        try status(&f, "Not reopened");
        try testing.expectEqual(n, try r.count(".unread"));
        const has_text = if (f.frame.documents.find(try r.path("p/a.zig"))) |a| a.buf.isModified() else false;
        try testing.expectEqual(s.text, has_text);
        // a text that no panel's tab shows gets one
        if (s.text) try testing.expect(tabOf(&f, try r.path("p/a.zig")) != null);
    }
    // cut within the text's own part, and nothing of ours at all
    for ([_][]const u8{ good[0..60], "", "\x00\x00\x00" }, 3..) |bad, n| {
        try std.Io.Dir.cwd().writeFile(testing.io, .{ .sub_path = try r.filePath("p"), .data = bad });
        var f: Fixture = undefined;
        try r.open(&f, "p");
        defer f.deinit();
        try status(&f, "Not reopened");
        try testing.expectEqual(n, try r.count(".unread"));
    }
}

test "ide session: fields of an older and a newer build" {
    var r: Rig = undefined;
    try r.init(testing.io);
    defer r.deinit();
    try leave(&r);
    const arena = r.arena.allocator();
    const got = try file.read(arena, try r.bytes("p"));
    const parts = try arena.dupe(file.Part, got.parts);
    for (parts) |*p| {
        if (std.mem.eql(u8, p.name, "places")) p.bytes = ".{ .font_size = 14, .not_there_yet = .{ 1, 2 } }";
        if (std.mem.eql(u8, p.name, "files open")) p.bytes = ".{}";
    }
    var out: std.Io.Writer.Allocating = .init(arena);
    try file.write(&out.writer, got.root, parts);
    try std.Io.Dir.cwd().writeFile(testing.io, .{ .sub_path = try r.filePath("p"), .data = out.written() });
    var f: Fixture = undefined;
    try r.open(&f, "p");
    defer f.deinit();
    try testing.expectEqual(@as(f32, 14), f.frame.font_size);
    try testing.expectEqualStrings(changed, try r.textOf(&f, "p/a.zig"));
    try testing.expectEqual(@as(usize, 0), try r.count(".unread"));
}

test "ide session: where nothing can be kept, closing asks, and what was kept stays" {
    var r: Rig = undefined;
    defer faulty.fault = .none;
    try r.init(faulty.io());
    defer r.deinit();
    try leave(&r);
    const before = try r.bytes("p");
    for ([_]faulty.Fault{ .full, .sync, .rename }) |fault| {
        var f: Fixture = undefined;
        try r.open(&f, "p");
        try f.typeText("more ");
        faulty.fault = fault;
        const kept = try Session.keep(&f.frame);
        const question = try unsaved.question(&f.frame, r.arena.allocator());
        faulty.fault = .none;
        f.deinit();
        try testing.expect(!kept and question != null);
        try testing.expectEqualStrings(before, try r.bytes("p"));
    }
    // a damaged one that cannot be put aside is not written over
    const bad = before[0 .. before.len - 3];
    try std.Io.Dir.cwd().writeFile(testing.io, .{ .sub_path = try r.filePath("p"), .data = bad });
    faulty.fault = .rename;
    var f: Fixture = undefined;
    try r.open(&f, "p");
    defer f.deinit();
    faulty.fault = .none;
    try status(&f, "keeps none");
    try testing.expectEqualStrings(changed, try r.textOf(&f, "p/a.zig"));
    try testing.expect(!try Session.keep(&f.frame));
    f.h.now_us += Session.most_us;
    for (0..3) |_| try f.step();
    try testing.expectEqualStrings(bad, try r.bytes("p"));
}

/// Steps until the write that runs is over.
fn settle(f: *Fixture) !void {
    var tries: usize = 0;
    while (f.frame.session.job != null) : (tries += 1) {
        if (tries == 3000) return error.TestUnexpectedResult;
        try testing.io.sleep(.fromMilliseconds(5), .awake);
        try f.step();
    }
}

test "ide session: written while the window is used, once the text rests, so that a crash loses little" {
    var r: Rig = undefined;
    defer faulty.fault = .none;
    try r.init(faulty.io());
    defer r.deinit();
    var f: Fixture = undefined;
    try r.open(&f, "p");
    defer f.deinit();
    try r.show(&f, "p/a.zig");
    f.h.now_us += Session.rest_us;
    try f.step();
    try settle(&f);
    try testing.expect(std.mem.find(u8, try r.bytes("p"), "// new") == null);
    try f.typeText("// new\n");
    try testing.expect(f.frame.session.job == null);
    try testing.expect((f.frame.redraw_in_us orelse 0) != 0);
    f.h.now_us += Session.rest_us;
    try f.step();
    try settle(&f);
    try testing.expect(std.mem.find(u8, try r.bytes("p"), changed) != null);
    // nothing more to write
    f.h.now_us += Session.most_us;
    for (0..2) |_| try f.step();
    try testing.expect(f.frame.session.job == null);

    // a disk that is full is said, and tried again later
    faulty.fault = .full;
    try f.typeText("x");
    f.h.now_us += Session.rest_us;
    try f.step();
    try settle(&f);
    try status(&f, "could not be written");
    try testing.expect(std.mem.find(u8, try r.bytes("p"), changed) != null);
    faulty.fault = .none;
    f.h.now_us += 60 * std.time.us_per_s;
    try f.step();
    try settle(&f);
    try testing.expect(std.mem.find(u8, try r.bytes("p"), "// new\nx") != null);
    // while it is written, a reload waits
    try testing.expectEqual(null, settled.waitsUntil(&f.frame));
}

test "ide session: a start that does not get far takes the texts alone, and then nothing" {
    var r: Rig = undefined;
    try r.init(testing.io);
    defer r.deinit();
    try leave(&r);
    const note = try r.arena.allocator().print("{s}.opening", .{try r.filePath("p")});
    const good = try r.bytes("p");
    for ([_][]const u8{ "1", "11" }, [_]bool{ true, false }) |before, text| {
        try std.Io.Dir.cwd().writeFile(testing.io, .{ .sub_path = try r.filePath("p"), .data = good });
        try std.Io.Dir.cwd().writeFile(testing.io, .{ .sub_path = note, .data = before });
        var f: Fixture = undefined;
        try r.open(&f, "p");
        defer f.deinit();
        try testing.expectEqual(text, f.frame.documents.find(try r.path("p/a.zig")) != null);
        try testing.expectEqual(null, tabOf(&f, try r.path("p/b.txt")));
        try testing.expectEqual(@as(usize, 1), try r.count(".unread"));
        // some frames later it is a good start
        try testing.expectEqual(@as(usize, 1), try r.count(".opening"));
        for (0..5) |_| try f.step();
        try testing.expectEqual(@as(usize, 0), try r.count(".opening"));
    }
}

test "ide session: a second window on the project keeps none, and asks" {
    var r: Rig = undefined;
    try r.init(testing.io);
    defer r.deinit();
    try leave(&r);
    var a: Fixture = undefined;
    try r.open(&a, "p");
    defer a.deinit();
    var b: Fixture = undefined;
    try r.open(&b, "p");
    defer b.deinit();
    try status(&b, "Another window");
    try testing.expect(b.frame.documents.find(try r.path("p/a.zig")) == null);
    try testing.expect(!try Session.keep(&b.frame));
    try testing.expect(try Session.keep(&a.frame));
}

test "ide session: another project closes the files of the one before, which come back with it" {
    var r: Rig = undefined;
    try r.init(testing.io);
    defer r.deinit();
    try leave(&r);
    var f: Fixture = undefined;
    try r.open(&f, "p");
    defer f.deinit();
    try f.frame.queue.push("open_project", .{ .string = try r.path("q") });
    for (0..3) |_| try f.step();
    try testing.expectEqual(@as(usize, 0), f.frame.documents.list.items.len);
    try testing.expectEqual(null, tabOf(&f, try r.path("p/a.zig")));
    try r.show(&f, "q/b.txt");
    try f.typeText("zero\n");
    // an unknown folder changes nothing
    try f.frame.queue.push("open_project", .{ .string = try r.path("none") });
    for (0..3) |_| try f.step();
    try testing.expectEqualStrings("zero\none\ntwo\nthree\n", try r.textOf(&f, "q/b.txt"));
    try f.frame.queue.push("open_project", .{ .string = try r.path("p") });
    for (0..3) |_| try f.step();
    try testing.expectEqualStrings(changed, try r.textOf(&f, "p/a.zig"));
    try testing.expect(tabOf(&f, try r.path("p/b.txt")) != null);
    try testing.expectEqual(null, tabOf(&f, try r.path("q/b.txt")));
    // and the same one again, nothing
    try f.frame.queue.push("open_project", .{ .string = try r.path("p") });
    for (0..3) |_| try f.step();
    try testing.expectEqualStrings(changed, try r.textOf(&f, "p/a.zig"));
}

test "ide session: files open without a project come along to one" {
    var r: Rig = undefined;
    try r.init(testing.io);
    defer r.deinit();
    var f: Fixture = undefined;
    try r.open(&f, null);
    try r.show(&f, "q/b.txt");
    try f.typeText("zero\n");
    try f.frame.queue.push("open_project", .{ .string = try r.path("p") });
    for (0..3) |_| try f.step();
    try testing.expectEqualStrings("zero\none\ntwo\nthree\n", try r.textOf(&f, "q/b.txt"));
    // they are that project's now, and no other's
    try testing.expectError(error.FileNotFound, r.bytes(""));
    try testing.expect(std.mem.find(u8, try r.bytes("p"), "zero") != null);
    f.deinit();
}

test "ide session: nothing of what runs is written, the agents' tokens least of all" {
    var r: Rig = undefined;
    try r.init(testing.io);
    defer r.deinit();
    var endpoint: Fake = .{ .gpa = testing.allocator };
    defer endpoint.deinit();
    var f: Fixture = undefined;
    try r.open(&f, "p");
    defer f.deinit();
    try r.show(&f, "p/a.zig");
    f.frame.mcp.starter = .{ .ctx = &endpoint, .start = Fake.start };
    try testing.expect(try f.frame.mcp.ensure(testing.io));
    try f.frame.output.buf.setSelections(&.{.at(0)}, 0);
    try testing.expect(try Session.keep(&f.frame));
    const written = try r.bytes("p");
    try testing.expect(std.mem.find(u8, written, &f.frame.mcp.token) == null);
    // these parts and no others: what is added is thought about first
    const got = try file.read(r.arena.allocator(), written);
    const names = [_][]const u8{ "files open", "panels", "tabs", "places", "folders open" };
    try testing.expectEqual(names.len, got.parts.len);
    for (names, got.parts) |name, p| try testing.expectEqualStrings(name, p.name);
}

test "ide session: turned off, nothing is kept and closing asks" {
    var r: Rig = undefined;
    try r.init(testing.io);
    defer r.deinit();
    try leave(&r);
    {
        // a file from before stays, and is said
        var f: Fixture = undefined;
        try r.openUser(&f, "p", "restore_session: 0\n");
        defer f.deinit();
        try status(&f, "kept before");
        try testing.expect(!try Session.keep(&f.frame));
        _ = try r.bytes("p");
        const text = try f.frame.userText(r.arena.allocator());
        try testing.expect(std.mem.find(u8, text, "restore_session") != null);
        // on again, the file is not written over unread
        try Session.turn(&f.frame, true);
        try testing.expectEqual(@as(usize, 1), try r.count(".unread"));
    }
    var f: Fixture = undefined;
    try r.open(&f, "p");
    defer f.deinit();
    try f.frame.queue.push("edit_user_theme", .{});
    for (0..3) |_| try f.step();
    try f.click(.left, "###restore_session");
    try testing.expect(!f.frame.session.on);
    try testing.expectError(error.FileNotFound, r.bytes("p"));
    try testing.expect(!try Session.keep(&f.frame));
}
