//! Tests: a folder opened as the project, shown in the Files view as a
//! tree whose folders open and close, scrolled, a row opened by the keys;
//! files written since shown; the recent projects kept in the user file.

const std = @import("std");
const frame_test = @import("frame.zig");
const harness = @import("../../ui/core/_test/harness.zig");
const Panel = @import("../../ui/panels/Panel.zig");
const Tab = Panel.Tab;

const testing = std.testing;
const Fixture = frame_test.Fixture;

/// Focuses the Files tab.
fn focusFiles(f: *Fixture) !*Tab {
    var it: ?*Panel = f.frame.tree.root;
    while (it) |p| : (it = p.nextPre(f.frame.tree.root)) {
        for (p.tabs.items) |t| if (std.mem.eql(u8, t.view, "files")) {
            f.frame.tree.focusTab(p, t);
            f.frame.tree.focusPanel(p);
            return t;
        };
    }
    return error.TestUnexpectedResult;
}

/// The number of rows the Files view shows.
fn rowCount(f: *Fixture, arena: std.mem.Allocator) !usize {
    const p = if (f.frame.projects.current) |*p| p else return error.TestUnexpectedResult;
    return (try p.tree.rows(arena, testing.io, .{})).len;
}

fn rowKey(buf: []u8, tab: *const Tab, i: usize) ![]const u8 {
    return std.fmt.bufPrint(buf, "##file_{d}_{d}", .{ tab.id, i });
}

test "ide files: a folder opened as the project shows as a tree; a click opens and closes a folder" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.createDirPath(io, "sub/deeper");
    try tmp.dir.writeFile(io, .{ .sub_path = "sub/in.txt", .data = "" });
    try tmp.dir.writeFile(io, .{ .sub_path = "top.txt", .data = "" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    const tab = try focusFiles(&f);
    for (0..3) |_| try f.step();
    try testing.expect(f.frame.projects.named);
    try testing.expectEqual(@as(usize, 2), try rowCount(&f, a));

    var key: [64]u8 = undefined;
    try f.click(.left, try rowKey(&key, tab, 0));
    try testing.expectEqual(@as(usize, 4), try rowCount(&f, a));
    try f.click(.left, try rowKey(&key, tab, 0));
    try testing.expectEqual(@as(usize, 2), try rowCount(&f, a));

    // a file chosen by the keys opens in a text tab
    try f.key(.down, 0);
    try f.key(.down, 0);
    try f.key(.@"return", 0);
    try f.step();
    const opened = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expect(std.mem.endsWith(u8, opened.expr, "top.txt"));

    // the recent projects are written to the user file and read back
    const text = try f.frame.userText(testing.allocator);
    defer testing.allocator.free(text);
    try testing.expect(std.mem.find(u8, text, "recent_project") != null);
    var back: Fixture = undefined;
    back.cache = .init(testing.allocator);
    defer back.cache.deinit();
    try back.frame.init(testing.allocator, f.frame.fonts, text);
    defer back.frame.deinit();
    try testing.expectEqual(@as(usize, 1), back.frame.projects.recent.items.len);
    try testing.expect(std.mem.endsWith(u8, back.frame.projects.recent.items[0], &tmp.sub_path));
}

test "ide files: the Files view scrolls a long folder, and Return opens the row the arrows select" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var name_buf: [16]u8 = undefined;
    for (0..40) |i| try tmp.dir.writeFile(io, .{ .sub_path = try std.fmt.bufPrint(&name_buf, "f{d:0>2}.txt", .{i}), .data = "" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open_project", .{ .string = try arena.allocator().print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    const tab = try focusFiles(&f);
    for (0..3) |_| try f.step();
    // the last is out of sight
    var key: [64]u8 = undefined;
    const root = f.h.state.rootBox() orelse return error.TestUnexpectedResult;
    try testing.expect(harness.findKey(root, try rowKey(&key, tab, 39)) == null);
    for (0..39) |_| try f.key(.down, 0);
    const now = f.h.state.rootBox() orelse return error.TestUnexpectedResult;
    _ = harness.findKey(now, try rowKey(&key, tab, 38)) orelse return error.TestUnexpectedResult;
    try f.key(.@"return", 0);
    try f.step();
    const opened = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expect(std.mem.endsWith(u8, opened.expr, "f38.txt"));
}

test "ide files: a file saved shows in the Files view, and one written by another program once refreshed" {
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
    try f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    _ = try focusFiles(&f);
    for (0..2) |_| try f.step();
    try testing.expectEqual(@as(usize, 1), try rowCount(&f, a));

    // a form made by new_form is listed once saved
    const project = f.frame.projects.current orelse return error.TestUnexpectedResult;
    const path = try project.pathOf(a, "n.form.zig");
    try f.frame.queue.push("new_form", .{ .string = path });
    for (0..3) |_| try f.step();
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try f.frame.queue.push("save", .{ .tab = tab.id });
    for (0..2) |_| try f.step();
    try testing.expectEqual(@as(usize, 2), try rowCount(&f, a));

    // another program's file shows when the window is activated again
    try tmp.dir.writeFile(io, .{ .sub_path = "b.txt", .data = "" });
    try f.step();
    try testing.expectEqual(@as(usize, 2), try rowCount(&f, a));
    f.frame.projects.markStale();
    try f.step();
    try testing.expectEqual(@as(usize, 3), try rowCount(&f, a));
}

test "ide files: project_settings writes the settings file and opens it; saved, it is read again" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    try f.step();
    try f.frame.queue.push("project_settings", .{});
    for (0..3) |_| try f.step();
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expect(std.mem.endsWith(u8, tab.expr, "default.riptide_project"));
    const doc = f.frame.documents.find(tab.expr) orelse return error.TestUnexpectedResult;
    try doc.buf.replace(.{ .min = 0, .max = doc.buf.len() }, "run_step: demo\n");
    try f.frame.queue.push("save", .{ .tab = tab.id });
    try f.step();
    const project = f.frame.projects.current orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("demo", project.settings.runStep());

    // a folder that is not there is not opened
    try f.frame.queue.push("open_project", .{ .string = "no/such/folder/here" });
    try f.step();
    try testing.expectEqualStrings("Not opened: no such folder", f.frame.status);
}
