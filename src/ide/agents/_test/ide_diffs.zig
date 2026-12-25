//! Tests: Claude Code's `openDiff` through the server, as the CLI calls
//! it: a proposed edit in a tab of its own, its hunks accepted and
//! rejected one by one, those accepted answered `FILE_SAVED` and the file
//! left to Claude Code; a call of the same name replacing one; `close_tab`,
//! `closeAllDiffTabs`; the whole accepted into the buffer of an open file
//! with changes not saved; the tab before in front again; a diff closed
//! with its connection.

const std = @import("std");
const frame_test = @import("../../_test/frame.zig");
const Fake = @import("fake_endpoint.zig");
const ide_diffs = @import("../ide_diffs.zig");
const proposal_view = @import("../proposal_view.zig");

const testing = std.testing;
const Allocator = std.mem.Allocator;
const Fixture = frame_test.Fixture;

const handshake = [_][]const u8{
    \\{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"claude-code","version":"2.1.312"}}}
    ,
    \\{"jsonrpc":"2.0","method":"notifications/initialized"}
    ,
};

const old_text = "a\nb\nc\nd\ne\nf\ng\nh\ni\nj\nk\nl\n";
const new_text = "a\nB\nc\nd\ne\nf\ng\nh\ni\nj\nK\nl\n";

/// The answer to request `id`, the texts of its content joined by `|`.
fn answerOf(fake: *const Fake, a: Allocator, id: u32) ![]const u8 {
    const needle = try a.print("\"id\":{d},", .{id});
    for (fake.sent.items) |s| if (std.mem.find(u8, s.body, needle) != null) {
        const v = try std.json.parseFromSliceLeaky(std.json.Value, a, s.body, .{});
        const result = v.object.get("result") orelse return error.NoResult;
        var out: std.ArrayList(u8) = .empty;
        for (result.object.get("content").?.array.items, 0..) |c, i| {
            if (i != 0) try out.append(a, '|');
            try out.appendSlice(a, c.object.get("text").?.string);
        }
        return out.items;
    };
    return error.NotAnswered;
}

fn diffArgs(a: Allocator, path: []const u8, contents: []const u8, name: []const u8) ![]const u8 {
    const p = try std.json.Stringify.valueAlloc(a, path, .{});
    const c = try std.json.Stringify.valueAlloc(a, contents, .{});
    return a.print("{{\"old_file_path\":{s},\"new_file_path\":{s},\"new_file_contents\":{s},\"tab_name\":\"{s}\"}}", .{ p, p, c, name });
}

fn tabs(f: *Fixture) usize {
    var n: usize = 0;
    var it: ?*@import("../../../ui/__root__.zig").panels.Panel = f.frame.tree.root;
    while (it) |p| : (it = p.nextPre(f.frame.tree.root)) for (p.tabs.items) |t| {
        n += @intFromBool(std.mem.eql(u8, t.view, proposal_view.name));
    };
    return n;
}

test "ide agents claude diffs: hunks one by one, replaced, closed, the whole into a buffer, the connection gone" {
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "a.txt", .data = old_text });
    try tmp.dir.writeFile(io, .{ .sub_path = "b.txt", .data = old_text });
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const dir = try std.Io.Dir.cwd().realPathFileAlloc(io, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}), a);
    const file_a = try std.Io.Dir.path.join(a, &.{ dir, "a.txt" });
    const file_b = try std.Io.Dir.path.join(a, &.{ dir, "b.txt" });

    var fake: Fake = .{ .gpa = testing.allocator, .port = 23457 };
    defer fake.deinit();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    f.frame.claude_ide.core.starter = .{ .ctx = &fake, .start = Fake.start };
    try testing.expect(try f.frame.claude_ide.ensure(&f.frame));
    for (handshake) |h| try fake.message(1, h);
    try f.step();
    const props = &f.frame.claude_ide.proposals;

    // two hunks: the first accepted, the second rejected; the disk is left alone
    try fake.callTool(1, 10, "openDiff", try diffArgs(a, file_a, new_text, "t1"));
    try f.step();
    const p1 = props.byName("t1") orelse return error.TestUnexpectedResult;
    try testing.expectEqual(@as(usize, 2), p1.hunks.len);
    try testing.expectEqual(@as(usize, 1), tabs(&f));
    try ide_diffs.choose(&f.frame, p1, 0, .accepted);
    try f.step();
    try testing.expectError(error.NotAnswered, answerOf(&fake, a, 10));
    try ide_diffs.choose(&f.frame, p1, 1, .rejected);
    try f.step();
    const saved = "a\nB\nc\nd\ne\nf\ng\nh\ni\nj\nk\nl\n";
    try testing.expectEqualStrings("FILE_SAVED|" ++ saved, try answerOf(&fake, a, 10));
    try testing.expectEqualStrings(old_text, try tmp.dir.readFileAlloc(io, "a.txt", a, .limited(1 << 10)));
    try testing.expectEqual(@as(usize, 0), tabs(&f));
    try testing.expectEqual(@as(usize, 0), props.list.items.len);

    // the same name again replaces it in its tab; close_tab rejects
    try fake.callTool(1, 11, "openDiff", try diffArgs(a, file_b, new_text, "t2"));
    try f.step();
    try fake.callTool(1, 12, "openDiff", try diffArgs(a, file_b, "a\n", "t2"));
    try f.step();
    // answered at the next frame, the replacing call coming after it
    try f.step();
    try testing.expectEqualStrings("DIFF_REJECTED|t2", try answerOf(&fake, a, 11));
    try testing.expectEqual(@as(usize, 1), tabs(&f));
    try fake.callTool(1, 13, "close_tab", "{\"tab_name\":\"t2\"}");
    try f.step();
    try testing.expectEqualStrings("TAB_CLOSED", try answerOf(&fake, a, 13));
    try f.step();
    try testing.expectEqualStrings("DIFF_REJECTED|t2", try answerOf(&fake, a, 12));
    try testing.expectEqual(@as(usize, 0), tabs(&f));

    // two open, both closed
    try fake.callTool(1, 14, "openDiff", try diffArgs(a, file_b, new_text, "t3"));
    try fake.callTool(1, 15, "openDiff", try diffArgs(a, file_a, old_text, "t4"));
    try f.step();
    try testing.expectEqual(@as(usize, 2), tabs(&f));
    try fake.callTool(1, 16, "closeAllDiffTabs", "{}");
    try f.step();
    try testing.expectEqualStrings("CLOSED_2_DIFF_TABS", try answerOf(&fake, a, 16));
    try f.step();
    try testing.expectEqualStrings("DIFF_REJECTED|t3", try answerOf(&fake, a, 14));
    try testing.expectEqual(@as(usize, 0), tabs(&f));

    // the whole accepted into an open file with changes not saved: its
    // buffer is what is proposed against and takes it, and is saved once
    // Claude Code wrote the file
    const doc = try f.frame.documents.open(io, file_b);
    try f.frame.openFile(file_b);
    var edit = [_]@import("rstd").text.Replacement{.{ .range = .{ .min = 0, .max = 1 }, .text = "z" }};
    try testing.expect(try @import("../../file_edits.zig").apply(doc, &edit));
    try fake.callTool(1, 17, "openDiff", try diffArgs(a, file_b, new_text, "t5"));
    try f.step();
    const p5 = props.byName("t5") orelse return error.TestUnexpectedResult;
    try testing.expectEqual(@as(usize, 2), p5.hunks.len);
    try ide_diffs.choose(&f.frame, p5, null, .accepted);
    try f.step();
    try testing.expectEqualStrings("FILE_SAVED|" ++ new_text, try answerOf(&fake, a, 17));
    try testing.expect(doc.buf.isModified());
    try testing.expectEqualStrings(new_text, try doc.buf.slice(a, .{ .max = doc.buf.len() }));
    try testing.expectEqualStrings(old_text, try tmp.dir.readFileAlloc(io, "b.txt", a, .limited(1 << 10)));
    try tmp.dir.writeFile(io, .{ .sub_path = "b.txt", .data = new_text });
    f.frame.documents.stale = true;
    try f.step();
    try testing.expect(!doc.buf.isModified());
    try testing.expect(f.frame.disk_asked == null);

    // of two files' tabs, the one the diff covered is in front again
    try f.frame.openFile(file_a);
    try f.frame.openFile(file_b);
    const panel = f.frame.tree.focused;
    const covered = panel.tabs.items[0];
    f.frame.tree.focusTab(panel, covered);
    try fake.callTool(1, 20, "openDiff", try diffArgs(a, file_b, old_text, "t8"));
    try f.step();
    try testing.expect(panel.selected_tab != covered);
    try ide_diffs.choose(&f.frame, props.byName("t8") orelse return error.TestUnexpectedResult, null, .rejected);
    try f.step();
    try testing.expectEqual(covered, panel.selected_tab);

    // a tab the user closes rejects; a connection gone closes its diff
    try fake.callTool(1, 18, "openDiff", try diffArgs(a, file_a, new_text, "t6"));
    try f.step();
    const p6 = props.byName("t6") orelse return error.TestUnexpectedResult;
    f.frame.tree.closeTab(f.frame.tree.tabFromId(p6.tab) orelse return error.TestUnexpectedResult);
    try f.step();
    try testing.expectEqualStrings("DIFF_REJECTED|t6", try answerOf(&fake, a, 18));
    try fake.callTool(1, 19, "openDiff", try diffArgs(a, file_a, new_text, "t7"));
    try f.step();
    try testing.expectEqual(@as(usize, 1), tabs(&f));
    try fake.events.append(testing.allocator, .{ .closed = 1 });
    try f.step();
    try f.step();
    try testing.expectEqual(@as(usize, 0), tabs(&f));
    try testing.expectEqual(@as(usize, 0), props.list.items.len);
    try testing.expectEqualStrings(old_text, try tmp.dir.readFileAlloc(io, "a.txt", a, .limited(1 << 10)));
}
