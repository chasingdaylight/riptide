//! Tests: targets added by `add_target`, from its query and from a path,
//! selected, enabled, disabled and removed by the target commands; a
//! target's field edited in place in the Targets view; and a target made
//! from what a build's install step put in `zig-out/bin` (#331).

const std = @import("std");
const frame_test = @import("../../_test/frame.zig");
const project = @import("../../../project/__root__.zig");
const target_commands = @import("../target_commands.zig");
const text_view = @import("../../text_view.zig");
const views = @import("../watch/views.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

/// A fixture with the project `tmp` open.
fn openProject(f: *Fixture, a: std.mem.Allocator, tmp: *const testing.TmpDir) !*project.Project {
    try f.init();
    f.frame.io = testing.io;
    try f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    try f.step();
    return f.frame.projects.get(testing.io);
}

test "ide debugger targets: added from a path and from the query, selected, disabled and removed" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    const p = try openProject(&f, a, &tmp);
    defer f.deinit();
    const ts = &p.settings.debugging.targets;

    // a program in the project's folder, run in its own folder
    try f.frame.queue.push("add_target", .{ .string = try p.pathOf(a, "bin/app.exe") });
    try f.step();
    try testing.expectEqual(@as(usize, 1), ts.items.len);
    try testing.expectEqualStrings("bin/app.exe", ts.items[0].executable);
    try testing.expectEqualStrings("bin/", ts.items[0].working_directory);
    try testing.expect(ts.items[0].enabled);
    const text = try tmp.dir.readFileAlloc(io, project.Settings.file_name, a, .limited(1 << 16));
    try testing.expect(std.mem.find(u8, text, "bin/app.exe") != null);

    // from the query: the program typed, the one target enabled
    try f.frame.queue.push("add_target", .{});
    try f.step();
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    const q = &(try f.frame.panel_frame.states.get(text_view.TabState, tab.id)).query;
    try testing.expect(q.open and q.kind == .add_target);
    q.edit.len = 0;
    try f.typeText(try p.pathOf(a, "tool.exe"));
    try f.key(.@"return", 0);
    try f.step();
    try testing.expectEqual(@as(usize, 2), ts.items.len);
    try testing.expectEqualStrings("tool.exe", ts.items[1].executable);
    try testing.expectEqualStrings("", ts.items[1].working_directory);
    try testing.expect(!ts.items[0].enabled and ts.items[1].enabled);

    // the commands on a target by its number
    try f.frame.queue.push("select_target", .{ .string = "1" });
    try f.step();
    try testing.expect(ts.items[0].enabled and !ts.items[1].enabled);
    try f.frame.queue.push("enable_target", .{ .string = "2" });
    try f.step();
    try testing.expect(ts.items[0].enabled and ts.items[1].enabled);
    try f.frame.queue.push("disable_target", .{ .string = "1" });
    try f.step();
    try testing.expect(!ts.items[0].enabled);
    try f.frame.queue.push("remove_target", .{ .string = "1" });
    try f.step();
    try testing.expectEqual(@as(usize, 1), ts.items.len);
    try testing.expectEqualStrings("tool.exe", ts.items[0].executable);

    // with no number, the targets are listed to choose from
    try f.frame.queue.push("disable_target", .{});
    try f.step();
    try testing.expect(f.frame.lister.open);
    const rows = try target_commands.items(&f.frame, a, f.frame.lister.filter_tag);
    try testing.expectEqual(@as(usize, 1), rows.len);
    try testing.expectEqualStrings("disable_target", rows[0].command);
    try testing.expectEqualStrings("1", rows[0].string);
}

test "ide debugger targets: a target's arguments edited in place in the Targets view" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try tmp.dir.writeFile(io, .{ .sub_path = project.Settings.file_name, .data = "target: { executable: \"app.exe\", enabled: 1 }\n" });
    var f: Fixture = undefined;
    const p = try openProject(&f, a, &tmp);
    defer f.deinit();

    try f.frame.queue.push(views.targets_name, .{ .panel = f.frame.tree.focused.id });
    try f.step();
    try f.step();
    // the target's row, below Add Target's, opened: label, executable, then arguments
    for (0..2) |_| try f.key(.down, 0);
    try f.key(.@"return", 0);
    for (0..3) |_| try f.key(.down, 0);
    try f.key(.right, 0);
    try f.typeText("--fast");
    try f.key(.@"return", 0);
    try f.step();
    try testing.expectEqualStrings("--fast", p.settings.debugging.targets.items[0].arguments);
    const text = try tmp.dir.readFileAlloc(io, project.Settings.file_name, a, .limited(1 << 16));
    try testing.expect(std.mem.find(u8, text, "--fast") != null);

    // Add Target's row asks for a program
    for (0..4) |_| try f.key(.up, 0);
    try f.key(.@"return", 0);
    try f.step();
    try testing.expectEqualStrings("Add Target", f.frame.status);
}

test "ide debugger targets: one launched by its command, though it is not the enabled one" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = project.Settings.file_name, .data = "target: { executable: \"a.exe\", enabled: 1 }\ntarget: { executable: \"b.exe\" }\n" });
    var f: Fixture = undefined;
    _ = try openProject(&f, a, &tmp);
    defer f.deinit();
    const d = &f.frame.debugger;

    // no engine here: the messages wait
    try f.frame.queue.push("launch_and_run", .{ .string = "2" });
    try f.step();
    try f.step();
    try testing.expectEqual(@as(usize, 2), d.msgs.items.len);
    try testing.expect(std.mem.endsWith(u8, d.msgs.items[0].cmd_line[0], "b.exe"));
    try testing.expect(!d.msgs.items[1].run_flags.stop_on_entry_point);
    try testing.expect(d.launch_only == null);
}

test "ide debugger targets: a target made from the program the install step put in zig-out" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try tmp.dir.writeFile(io, .{ .sub_path = "build.zig", .data = "" });
    try tmp.dir.createDirPath(io, "zig-out/bin");
    try tmp.dir.writeFile(io, .{ .sub_path = "zig-out/bin/app.exe", .data = "" });
    var f: Fixture = undefined;
    const p = try openProject(&f, a, &tmp);
    defer f.deinit();

    try testing.expect(try target_commands.fromInstall(&f.frame, a));
    const ts = p.settings.debugging.targets.items;
    try testing.expectEqual(@as(usize, 1), ts.len);
    try testing.expectEqualStrings("zig-out/bin/app.exe", ts[0].executable);
    try testing.expectEqualStrings("zig-out/bin/", ts[0].working_directory);
    // a target to launch is there: nothing more is made
    try testing.expect(!try target_commands.fromInstall(&f.frame, a));

    // two programs: which one is not known
    p.settings.debugging.targets.clearRetainingCapacity();
    try tmp.dir.writeFile(io, .{ .sub_path = "zig-out/bin/other.exe", .data = "" });
    try testing.expect(!try target_commands.fromInstall(&f.frame, a));
}
