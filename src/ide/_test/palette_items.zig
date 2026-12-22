//! Tests: the palette lists the settings, the recent projects and the
//! project's files after the commands, matched by what is typed, and opens
//! the one chosen; `open_recent_project` lists the recent projects alone.

const std = @import("std");
const core = @import("../../ui/core/__root__.zig");
const frame_test = @import("frame.zig");
const palette_items = @import("../palette_items.zig");
const user_settings_view = @import("../user_settings_view.zig");
const Item = @import("../../ui/commands/Item.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const m = core.wm.modifier;

/// The index of the first row named `name`, or running `command`.
fn at(items: []const Item, name: []const u8) !usize {
    for (items, 0..) |it, i| if (std.mem.eql(u8, it.name, name) or std.mem.eql(u8, it.command, name)) return i;
    return error.TestUnexpectedResult;
}

test "ide palette items: files after the commands, matched, opened by Return" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.createDirPath(io, "src");
    try tmp.dir.writeFile(io, .{ .sub_path = "src/widget_maker.zig", .data = "" });
    try tmp.dir.writeFile(io, .{ .sub_path = "notes.txt", .data = "" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 1200, .y = 900 };
    f.frame.io = io;
    try f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    for (0..2) |_| try f.step();
    try f.openSamples();
    try f.key(.p, m.ctrl | m.shift);
    try testing.expect(f.frame.lister.open);

    // the tab's and the window's settings, the recent project, the user's
    // and the project's settings, then the files
    const all = try palette_items.of(&f.frame, a);
    try testing.expectEqual(@as(usize, 0), try at(all, "Tab Font Size"));
    try testing.expectEqual(@as(usize, 1), try at(all, "Show Line Numbers"));
    try testing.expect(try at(all, "Use Project Theme") < try at(all, "open_project"));
    try testing.expect(try at(all, "open_project") < try at(all, "User Theme"));
    try testing.expect(try at(all, "User Theme") < try at(all, "Project Theme"));
    try testing.expect(try at(all, "Project Theme") < try at(all, "notes.txt"));
    try testing.expectEqualStrings("Run Step", all[try at(all, "Run Step")].name);
    try testing.expectEqualStrings("run", all[try at(all, "Run Step")].detail);
    const last = all[all.len - 1];
    try testing.expectEqualStrings("widget_maker.zig", last.name);
    try testing.expectEqualStrings("src", last.detail);

    // what is typed matches no command, and the file
    try f.typeText("widget mak");
    const project = f.frame.projects.current orelse return error.TestUnexpectedResult;
    const file = try project.pathOf(a, "src" ++ std.fs.path.sep_str ++ "widget_maker.zig");
    _ = try f.center(try a.print("###item_open_{s}", .{file}));
    try f.key(.@"return", 0);
    try f.step();
    try testing.expect(!f.frame.lister.open);
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(file, tab.expr);
}

test "ide palette items: open_recent_project lists the recent projects alone, and opens one" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.createDirPath(io, "one");
    try tmp.dir.createDirPath(io, "two");
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 1200, .y = 900 };
    f.frame.io = io;
    for ([_][]const u8{ "one", "two" }) |name| {
        try f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}/{s}", .{ tmp.sub_path, name }) });
        try f.step();
    }
    try testing.expectEqual(@as(usize, 2), f.frame.projects.recent.items.len);
    try testing.expect(std.mem.endsWith(u8, f.frame.projects.recent.items[0], "two"));

    try f.frame.queue.push("open_recent_project", .{});
    for (0..2) |_| try f.step();
    try testing.expect(f.frame.lister.open);
    try testing.expect(f.center("###row_exit") catch null == null);
    const listed = try palette_items.of(&f.frame, a);
    try testing.expectEqual(@as(usize, 2), listed.len);

    // the arrows choose the second, the older
    try f.key(.down, 0);
    try f.key(.down, 0);
    try f.key(.@"return", 0);
    try f.step();
    const current = f.frame.projects.current orelse return error.TestUnexpectedResult;
    try testing.expect(std.mem.endsWith(u8, current.root, "one"));
    try testing.expect(std.mem.endsWith(u8, f.frame.projects.recent.items[0], "one"));
}

test "ide palette items: a setting chosen shows where it is set" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 1200, .y = 900 };
    f.frame.io = io;
    try f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    for (0..2) |_| try f.step();

    try f.key(.p, m.ctrl | m.shift);
    try f.typeText("project theme");
    try f.click(.left, "###item_edit_project_theme_");
    const shown = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(user_settings_view.project_name, shown.view);

    try f.openSamples();
    for (0..2) |_| try f.step();
    try f.key(.p, m.ctrl | m.shift);
    try f.typeText("tab font size");
    try f.click(.left, "###item_tab_settings_");
    try testing.expect(f.frame.panel_frame.tab_settings.open);
}
