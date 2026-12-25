//! Tests: the Files view's hidden and ignored entries, its filter, and
//! its actions on files of a test's own folder, with a shell of the
//! test's that deletes in place of the recycle bin and opens nothing.

const std = @import("std");
const file_actions = @import("../file_actions.zig");
const files_view = @import("../files_view.zig");
const frame_test = @import("frame.zig");
const Panel = @import("../../ui/panels/Panel.zig");
const Tab = Panel.Tab;

const Allocator = std.mem.Allocator;
const testing = std.testing;
const Fixture = frame_test.Fixture;

/// What the shell of the test was last asked, and of which file.
var asked: []const u8 = "";
var asked_path: [512]u8 = undefined;
var asked_len: usize = 0;

fn note(what: []const u8, file: []const u8) void {
    asked = what;
    @memcpy(asked_path[0..file.len], file);
    asked_len = file.len;
}

fn recycle(_: Allocator, file: []const u8) file_actions.ShellError!void {
    note("recycle", file);
    std.Io.Dir.cwd().deleteFile(testing.io, file) catch return error.Failed;
}

fn open(_: Allocator, file: []const u8) file_actions.ShellError!void {
    note("open", file);
}

fn reveal(_: Allocator, file: []const u8) file_actions.ShellError!void {
    note("reveal", file);
}

fn focusFiles(f: *Fixture) !*Tab {
    var it: ?*Panel = f.frame.tree.root;
    while (it) |p| : (it = p.nextPre(f.frame.tree.root)) {
        for (p.tabs.items) |t| if (std.mem.eql(u8, t.view, files_view.name)) {
            f.frame.tree.focusTab(p, t);
            f.frame.tree.focusPanel(p);
            return t;
        };
    }
    return error.TestUnexpectedResult;
}

/// The rows' names, as the tab shows them.
fn names(f: *Fixture, a: Allocator, st: *const files_view.TabState) ![]const u8 {
    const p = if (f.frame.projects.current) |*p| p else return error.TestUnexpectedResult;
    var out: std.ArrayList(u8) = .empty;
    for (try p.tree.rows(a, testing.io, st.options())) |r| {
        if (out.items.len != 0) try out.append(a, ' ');
        try out.appendSlice(a, r.node.name);
    }
    return out.items;
}

/// Selects the row named `name`.
fn select(f: *Fixture, a: Allocator, st: *files_view.TabState, name: []const u8) !void {
    const p = if (f.frame.projects.current) |*p| p else return error.TestUnexpectedResult;
    for (try p.tree.rows(a, testing.io, st.options()), 1..) |r, i| if (std.mem.eql(u8, r.node.name, name)) {
        st.cursor[1] = @intCast(i);
        return;
    };
    return error.TestUnexpectedResult;
}

/// Whether a tab shows a file whose path ends in `end`.
fn shows(f: *Fixture, end: []const u8) bool {
    var it: ?*Panel = f.frame.tree.root;
    while (it) |p| : (it = p.nextPre(f.frame.tree.root)) for (p.tabs.items) |t| {
        if (std.mem.endsWith(u8, t.expr, end)) return true;
    };
    return false;
}

fn run(f: *Fixture, tab: *const Tab, name: []const u8, string: []const u8) !void {
    try f.frame.queue.push(name, .{ .tab = tab.id, .string = string });
    try f.step();
    try f.step();
}

test "ide file actions: hidden and ignored files, a filter, and the actions on a file" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.createDirPath(io, "sub");
    try tmp.dir.writeFile(io, .{ .sub_path = ".gitignore", .data = "*.log\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "a.zig", .data = "" });
    try tmp.dir.writeFile(io, .{ .sub_path = "b.log", .data = "" });
    try tmp.dir.writeFile(io, .{ .sub_path = "sub/c.zig", .data = "" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    f.frame.shell = .{ .recycle = recycle, .open = open, .reveal = reveal };
    try f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    const tab = try focusFiles(&f);
    for (0..3) |_| try f.step();
    const st = try f.frame.panel_frame.states.get(files_view.TabState, tab.id);

    // hidden and ignored entries are shown, or left out
    try testing.expectEqualStrings("sub .gitignore a.zig b.log", try names(&f, a, st));
    try run(&f, tab, "toggle_ignored_files", "");
    try testing.expectEqualStrings("sub a.zig", try names(&f, a, st));
    try run(&f, tab, "toggle_ignored_files", "");

    // a file with an error, and its folder, in the error's color; one with a warning in the warning's
    const root = try f.frame.projects.absolute(a, io, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}));
    f.frame.problem_list.items = &.{
        .{ .path = try std.Io.Dir.path.join(a, &.{ root, "sub", "c.zig" }), .line = 1, .severity = .@"error", .message = "" },
        .{ .path = try std.Io.Dir.path.join(a, &.{ root, "a.zig" }), .line = 1, .severity = .warning, .message = "" },
    };
    const marks = try files_view.marksOf(&f.frame, a, io);
    const project = if (f.frame.projects.current) |*p| p else return error.TestUnexpectedResult;
    var rows = try project.tree.rows(a, io, .{});
    rows[0].node.open = true;
    rows = try project.tree.rows(a, io, .{});
    var tags: std.ArrayList(u8) = .empty;
    for (rows) |r| try tags.appendSlice(a, if (try marks.of(a, r)) |t| t[0..1] else "-");
    // sub, c.zig, .gitignore, a.zig, b.log
    try testing.expectEqualStrings("bb-n-", tags.items);
    rows[0].node.open = false;
    f.frame.problem_list.items = &.{};

    // the filter follows what is typed, and Escape takes it away
    try run(&f, tab, "filter_files", "");
    try testing.expect(st.query.open);
    try f.typeText("c.");
    try testing.expectEqualStrings("c.", st.filter());
    try testing.expectEqualStrings("sub c.zig", try names(&f, a, st));
    try f.key(.esc, 0);
    try testing.expectEqualStrings("", st.filter());
    try testing.expect(!st.query.open);

    // a new file in the folder selected, opened
    try select(&f, a, st, "sub");
    try run(&f, tab, "new_file", "n.zig");
    _ = try tmp.dir.statFile(io, "sub/n.zig", .{});
    try testing.expect(shows(&f, "n.zig"));
    // not deleted while a tab shows it
    try select(&f, a, st, "sub");
    try run(&f, tab, "delete_file", "");
    try testing.expectEqualStrings("", asked);
    try testing.expect(std.mem.startsWith(u8, f.frame.status, "Close n.zig first"));

    // renamed, then deleted through the shell
    try select(&f, a, st, "a.zig");
    try run(&f, tab, "rename_file", "m.zig");
    _ = try tmp.dir.statFile(io, "m.zig", .{});
    try select(&f, a, st, "m.zig");
    try run(&f, tab, "delete_file", "");
    try testing.expectEqualStrings("recycle", asked);
    try testing.expect(std.mem.endsWith(u8, asked_path[0..asked_len], "m.zig"));
    try testing.expectError(error.FileNotFound, tmp.dir.statFile(io, "m.zig", .{}));

    // the shell's other actions, and the path copied
    try select(&f, a, st, "b.log");
    try run(&f, tab, "show_in_explorer", "");
    try testing.expectEqualStrings("reveal", asked);
    try testing.expect(std.Io.Dir.path.isAbsolute(asked_path[0..asked_len]));
    try run(&f, tab, "open_with_default", "");
    try testing.expectEqualStrings("open", asked);
    try f.frame.queue.push("copy_path", .{ .tab = tab.id });
    try f.step();
    const copied = f.h.state.output.clipboard_text orelse return error.TestUnexpectedResult;
    try testing.expect(std.mem.endsWith(u8, copied, "b.log") and std.Io.Dir.path.isAbsolute(copied));
}
