//! Tests: a file opened in a text tab takes typing and Return, its tab is
//! marked until it is saved, it is saved in its line endings, and the
//! Files view lists a folder, scrolls it, and opens a row by the keys.

const std = @import("std");
const frame_test = @import("frame.zig");
const files_view = @import("../files_view.zig");
const text_view = @import("../text_view.zig");
const core = @import("../../ui/core/__root__.zig");
const harness = @import("../../ui/core/_test/harness.zig");
const Panel = @import("../../ui/panels/Panel.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const m = core.wm.modifier;

test "ide text: a file opens, is edited, marked and saved as it was" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "a.txt", .data = "one\r\ntwo\r\n" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const path = try arena.allocator().print(".zig-cache/tmp/{s}/a.txt", .{tmp.sub_path});

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open", .{ .string = path });
    for (0..3) |_| try f.step();
    const panel = f.frame.tree.focused;
    const tab = panel.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(text_view.name, tab.view);
    try testing.expectEqualStrings("a.txt", try text_view.title(arena.allocator(), tab, &f.frame));

    try f.typeText("x");
    try f.h.push(.{ .kind = .press, .key = .@"return" });
    try f.h.push(.{ .kind = .text, .string = "\n" });
    try f.step();
    try f.step();
    const doc = f.frame.documents.find(path) orelse return error.TestUnexpectedResult;
    const now = try doc.buf.slice(arena.allocator(), .{ .min = 0, .max = doc.buf.len() });
    try testing.expectEqualStrings("x\r\none\r\ntwo\r\n", now);
    try testing.expectEqualStrings("a.txt *", try text_view.title(arena.allocator(), tab, &f.frame));

    try f.key(.s, m.ctrl);
    try testing.expectEqualStrings("a.txt", try text_view.title(arena.allocator(), tab, &f.frame));
    const saved = try tmp.dir.readFileAlloc(io, "a.txt", arena.allocator(), .limited(1 << 10));
    try testing.expectEqualStrings("x\r\none\r\ntwo\r\n", saved);

    // undo takes the steps back, and the file opened again is the same tab
    try f.key(.z, m.ctrl);
    try f.key(.z, m.ctrl);
    try testing.expectEqual(@as(u64, 10), doc.buf.len());
    try f.frame.queue.push("open", .{ .string = path });
    try f.step();
    try testing.expectEqual(@as(usize, 1), panel.tabs.items.len);
}

test "ide text: the Files view lists a folder, folders first" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "b.txt", .data = "" });
    try tmp.dir.createDirPath(io, "sub");
    var b: files_view.Browser = .init(testing.allocator);
    defer b.deinit();
    try b.enter(".zig-cache");
    try b.enter("tmp");
    try b.enter(tmp.sub_path[0..]);
    try b.load(io);
    try testing.expectEqual(@as(usize, 3), b.entries.len);
    try testing.expectEqualStrings("..", b.entries[0].name);
    try testing.expectEqualStrings("sub", b.entries[1].name);
    try testing.expectEqualStrings("b.txt", b.entries[2].name);
    try b.enter("..");
    try testing.expectEqualStrings(".zig-cache" ++ std.fs.path.sep_str ++ "tmp", b.dir);
}

test "ide text: the Files view scrolls a long folder, and Return opens the row the arrows select" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var name_buf: [16]u8 = undefined;
    for (0..40) |i| try tmp.dir.writeFile(io, .{ .sub_path = try std.fmt.bufPrint(&name_buf, "f{d:0>2}.txt", .{i}), .data = "" });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.browser.enter(".zig-cache");
    try f.frame.browser.enter("tmp");
    try f.frame.browser.enter(tmp.sub_path[0..]);
    var it: ?*Panel = f.frame.tree.root;
    const files = find: while (it) |p| : (it = p.nextPre(f.frame.tree.root)) {
        for (p.tabs.items) |t| if (std.mem.eql(u8, t.view, "files")) break :find .{ p, t };
    } else return error.TestUnexpectedResult;
    f.frame.tree.focusTab(files[0], files[1]);
    f.frame.tree.focusPanel(files[0]);
    for (0..3) |_| try f.step();
    // `..` and the files; the last is out of sight
    var key_buf: [64]u8 = undefined;
    const root = f.h.state.rootBox() orelse return error.TestUnexpectedResult;
    try testing.expect(harness.findKey(root, try std.fmt.bufPrint(&key_buf, "f39.txt##file_{d}_40", .{files[1].id})) == null);
    for (0..40) |_| try f.key(.down, 0);
    const now = f.h.state.rootBox() orelse return error.TestUnexpectedResult;
    _ = harness.findKey(now, try std.fmt.bufPrint(&key_buf, "f38.txt##file_{d}_39", .{files[1].id})) orelse return error.TestUnexpectedResult;
    try f.key(.@"return", 0);
    try f.step();
    const opened = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expect(std.mem.endsWith(u8, opened.expr, "f38.txt"));
}

test "ide text: the Files view shows a file saved after the folder was listed, and one written by another program once refreshed" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "a.txt", .data = "one\n" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.browser.enter(".zig-cache");
    try f.frame.browser.enter("tmp");
    try f.frame.browser.enter(tmp.sub_path[0..]);
    for (0..2) |_| try f.step();
    try testing.expectEqual(@as(usize, 2), f.frame.browser.entries.len);

    // a form made by new_form is listed once saved
    const path = try a.print(".zig-cache/tmp/{s}/n.form.zig", .{tmp.sub_path});
    try f.frame.queue.push("new_form", .{ .string = path });
    for (0..3) |_| try f.step();
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try f.frame.queue.push("save", .{ .tab = tab.id });
    for (0..2) |_| try f.step();
    try testing.expectEqual(@as(usize, 3), f.frame.browser.entries.len);
    try testing.expectEqualStrings("n.form.zig", f.frame.browser.entries[2].name);

    // another program's file shows when the window is activated again
    try tmp.dir.writeFile(io, .{ .sub_path = "b.txt", .data = "" });
    try f.step();
    try testing.expectEqual(@as(usize, 3), f.frame.browser.entries.len);
    try f.frame.browser.refresh();
    try f.step();
    try testing.expectEqual(@as(usize, 4), f.frame.browser.entries.len);
}
