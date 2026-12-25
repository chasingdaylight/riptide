//! Tests: closing the last tab of a file or form with changes asks first,
//! and saves them, gives them up or leaves the tab open as answered; what
//! no tab shows is let go.

const std = @import("std");
const Design = @import("../../designer/Design.zig");
const frame_test = @import("frame.zig");
const panels = @import("../../ui/panels/__root__.zig");
const unsaved = @import("../unsaved.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

/// Starts `f` showing the file `path` in a tab, focused.
pub fn openIn(f: *Fixture, path: []const u8) !*panels.Tab {
    try f.init();
    errdefer f.deinit();
    f.frame.io = testing.io;
    try f.frame.queue.push("open", .{ .string = path });
    for (0..3) |_| try f.step();
    return f.frame.tree.focused.selected_tab orelse error.TestUnexpectedResult;
}

fn close(f: *Fixture, tab: *const panels.Tab) !void {
    try f.frame.queue.push("close_tab", .{ .tab = tab.id });
    try f.step();
}

test "ide close tab: a changed file is asked about, kept on cancel, given up on no" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "c.txt", .data = "one\n" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const path = try a.print(".zig-cache/tmp/{s}/c.txt", .{tmp.sub_path});

    var f: Fixture = undefined;
    const tab = try openIn(&f, path);
    defer f.deinit();
    const id = tab.id;
    try f.typeText("x");
    try f.step();

    try close(&f, tab);
    try testing.expectEqual(@as(?unsaved.Closing, .{ .tab = id }), f.frame.close_asked);
    try testing.expect(f.frame.tree.tabFromId(id) != null);
    try testing.expectEqualStrings("Save the changes to c.txt?", (try unsaved.closeQuestion(&f.frame, .{ .tab = id }, a)) orelse return error.TestUnexpectedResult);

    // canceled: the tab stays, and the next close asks again
    f.frame.close_asked = null;
    try unsaved.answerClose(&f.frame, .{ .tab = id }, null);
    try f.step();
    try testing.expect(f.frame.tree.tabFromId(id) != null);
    try close(&f, tab);
    try testing.expectEqual(@as(?unsaved.Closing, .{ .tab = id }), f.frame.close_asked);

    f.frame.close_asked = null;
    try unsaved.answerClose(&f.frame, .{ .tab = id }, .discard);
    try f.step();
    try testing.expect(f.frame.tree.tabFromId(id) == null);
    try testing.expect(f.frame.documents.find(path) == null);
    const kept = try tmp.dir.readFileAlloc(io, "c.txt", a, .limited(1 << 10));
    try testing.expectEqualStrings("one\n", kept);
}

test "ide close tab: yes saves the file, and a file another tab shows is not asked about" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "s.txt", .data = "one\n" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const path = try a.print(".zig-cache/tmp/{s}/s.txt", .{tmp.sub_path});

    var f: Fixture = undefined;
    const tab = try openIn(&f, path);
    defer f.deinit();
    try f.typeText("x ");
    try f.step();

    // a second tab of the file closes without a question
    const other = try f.frame.tree.openTab(tab.panel, tab.view);
    try f.frame.tree.setTabExpr(other, path);
    try close(&f, other);
    try testing.expectEqual(@as(?unsaved.Closing, null), f.frame.close_asked);
    try testing.expect(f.frame.documents.find(path) != null);

    const id = tab.id;
    try close(&f, tab);
    try testing.expectEqual(@as(?unsaved.Closing, .{ .tab = id }), f.frame.close_asked);
    f.frame.close_asked = null;
    try unsaved.answerClose(&f.frame, .{ .tab = id }, .save);
    try f.step();
    try testing.expect(f.frame.tree.tabFromId(id) == null);
    try testing.expect(f.frame.documents.find(path) == null);
    const saved = try tmp.dir.readFileAlloc(io, "s.txt", a, .limited(1 << 10));
    try testing.expectEqualStrings("x one\n", saved);
}

test "ide close tab: an unchanged file closes at once and is let go" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "u.txt", .data = "one\n" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const path = try arena.allocator().print(".zig-cache/tmp/{s}/u.txt", .{tmp.sub_path});

    var f: Fixture = undefined;
    const tab = try openIn(&f, path);
    defer f.deinit();
    try testing.expect(f.frame.documents.find(path) != null);
    const id = tab.id;
    try close(&f, tab);
    try testing.expectEqual(@as(?unsaved.Closing, null), f.frame.close_asked);
    try testing.expect(f.frame.tree.tabFromId(id) == null);
    try testing.expect(f.frame.documents.find(path) == null);
}

var released: usize = 0;
fn countRelease(_: *Design) void {
    released += 1;
}

test "ide close tab: a changed form is asked about, and given up, its surface first" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const path = try a.print(".zig-cache/tmp/{s}/g.form.zig", .{tmp.sub_path});

    var f: Fixture = undefined;
    const tab = try openIn(&f, path);
    defer f.deinit();
    released = 0;
    f.frame.designs.on_release = countRelease;
    const d = f.frame.targetDesign() orelse return error.TestUnexpectedResult;
    _ = try d.session.add(.button, 10, 10);

    const id = tab.id;
    try close(&f, tab);
    try testing.expectEqual(@as(?unsaved.Closing, .{ .tab = id }), f.frame.close_asked);
    try testing.expectEqualStrings("Save the changes to g.form.zig?", (try unsaved.closeQuestion(&f.frame, .{ .tab = id }, a)) orelse return error.TestUnexpectedResult);
    f.frame.close_asked = null;
    try unsaved.answerClose(&f.frame, .{ .tab = id }, .discard);
    try f.step();
    try testing.expect(f.frame.tree.tabFromId(id) == null);
    try testing.expect(f.frame.designs.find(path) == null);
    try testing.expectEqual(@as(usize, 1), released);
    try testing.expectError(error.FileNotFound, tmp.dir.readFileAlloc(testing.io, "g.form.zig", a, .limited(1 << 10)));
}
