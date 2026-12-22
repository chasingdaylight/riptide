//! Tests: a text tab types the indentation its file's lines use or its own
//! setting gives, saving takes trailing whitespace out unless the tab's
//! setting says not to, and the line endings are converted in one step.

const std = @import("std");
const frame_test = @import("frame.zig");
const whitespace = @import("../whitespace.zig");
const Indent = @import("rstd").text.whitespace.Indent;

const testing = std.testing;
const Fixture = frame_test.Fixture;

test "ide whitespace: indentation typed, trimmed on save, line endings converted" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "a.zig", .data = "fn a() {\n\tb;  \n}\n" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    const dir = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    try f.frame.queue.push("open_project", .{ .string = dir });
    try f.step();
    try f.frame.queue.push("open", .{ .string = try a.print("{s}/a.zig", .{dir}) });
    for (0..3) |_| try f.step();
    const doc = f.frame.documents.find(try a.print("{s}/a.zig", .{dir})) orelse return error.TestUnexpectedResult;
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;

    // the file's lines indent with tabs, so Tab types one
    try testing.expectEqual(@as(?Indent, .{ .tabs = true }), doc.indent);
    try f.key(.tab, 0);
    try testing.expectEqualStrings("\tfn a() {\n\tb;  \n}\n", try doc.buf.slice(a, .{ .max = doc.buf.len() }));
    // the tab's own setting
    try f.frame.tree.setTabSetting(tab, whitespace.indentation_setting, "2");
    try f.step();
    try f.key(.tab, 0);
    try testing.expectEqualStrings("\t  fn a() {\n\tb;  \n}\n", try doc.buf.slice(a, .{ .max = doc.buf.len() }));

    // saving takes the trailing spaces out, in a step of its own
    try f.frame.queue.push("save", .{ .tab = tab.id });
    try f.step();
    try testing.expectEqualStrings("\t  fn a() {\n\tb;\n}\n", try tmp.dir.readFileAlloc(io, "a.zig", a, .limited(1 << 10)));
    try testing.expect(!doc.buf.isModified());

    try f.frame.queue.push("use_crlf_line_endings", .{ .tab = tab.id });
    try f.step();
    try testing.expectEqualStrings("\t  fn a() {\r\n\tb;\r\n}\r\n", try doc.buf.slice(a, .{ .max = doc.buf.len() }));
    // a new line takes the new ending
    try f.typeText("\n");
    const after = try doc.buf.slice(a, .{ .max = doc.buf.len() });
    try testing.expectEqual(@as(usize, 4), std.mem.count(u8, after, "\r\n"));
    try testing.expectEqual(@as(usize, 4), std.mem.count(u8, after, "\n"));

    // a tab that does not trim, against the project's default
    try testing.expect(try whitespace.trims(&f.frame, tab));
    try f.frame.tree.setTabSetting(tab, whitespace.trim_setting, "0");
    try testing.expect(!try whitespace.trims(&f.frame, tab));
}
