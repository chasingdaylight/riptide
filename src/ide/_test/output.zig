//! Tests: the Output view's text: a run's command line with the quotes it
//! needs, and a place in a file it names, gone to by Return with the cursor
//! in it, a relative path from the project's folder.

const std = @import("std");
const frame_test = @import("frame.zig");
const output_view = @import("../output_view.zig");
const Build = @import("../../project/__root__.zig").Build;
const Output = @import("../output.zig").Output;

const testing = std.testing;
const Fixture = frame_test.Fixture;

test "ide output: a run's command line keeps the quotes of its arguments" {
    const gpa = testing.allocator;
    var build: Build = .init(gpa);
    defer build.deinit();
    build.argv = &.{ "zig", "build", "run-form", "--", "one", "two words" };
    build.runs = 1;
    var output: Output = try .init(gpa);
    defer output.deinit();
    try testing.expect(try output.sync(gpa, &build));
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const shown = try output.buf.slice(arena.allocator(), .{ .min = 0, .max = output.buf.len() });
    try testing.expectEqualStrings("zig build run-form -- one \"two words\"\n", shown);
}

test "ide output: Return on a place in the output opens its file there" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.createDirPath(io, "src");
    try tmp.dir.writeFile(io, .{ .sub_path = "src/main.zig", .data = "one\ntwo\nthree four\n" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    try f.step();
    const buf = &f.frame.output.buf;
    const out = "zig build\nsrc/main.zig:3:7: error: no\n";
    try buf.replace(.{ .min = 0, .max = 0 }, out);
    try testing.expect(try output_view.locationAt(&f.frame, a, buf, 3) == null);
    const at = (try output_view.locationAt(&f.frame, a, buf, 14)) orelse return error.TestExpectedLocation;
    try testing.expect(std.mem.endsWith(u8, at, "main.zig:3:7"));

    // the Output tab focused, its cursor in the place
    var it: ?*@import("../../ui/panels/Panel.zig") = f.frame.tree.root;
    while (it) |p| : (it = p.nextPre(f.frame.tree.root)) for (p.tabs.items) |t| {
        if (std.mem.eql(u8, t.view, output_view.name)) {
            f.frame.tree.focusTab(p, t);
            f.frame.tree.focusPanel(p);
        }
    };
    try f.step();
    try buf.setSelections(&.{.at(14)}, 0);
    try f.key(.@"return", 0);
    try f.step();
    const t = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expect(std.mem.endsWith(u8, t.expr, "main.zig"));
    const d = f.frame.documents.find(t.expr) orelse return error.TestUnexpectedResult;
    const pt = d.buf.pointOf(d.buf.primarySelection().cursor);
    try testing.expectEqual(@as(u64, 2), pt.row);
    try testing.expectEqual(@as(u64, 6), pt.column);
}
