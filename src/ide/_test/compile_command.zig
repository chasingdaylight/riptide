//! Tests: Show Compile Command writes the command of the C file shown, from
//! the project's `compile_commands.json`, in the Output view, and says when
//! the file has no entry or the project no database.

const std = @import("std");
const frame_test = @import("frame.zig");
const Panel = @import("../../ui/panels/Panel.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

/// The tab that shows the file whose path ends in `end`.
fn tabOf(f: *Fixture, end: []const u8) !*Panel.Tab {
    var it: ?*Panel = f.frame.tree.root;
    while (it) |p| : (it = p.nextPre(f.frame.tree.root)) for (p.tabs.items) |t| {
        if (std.mem.endsWith(u8, t.expr, end)) return t;
    };
    return error.TestUnexpectedResult;
}

fn show(f: *Fixture, root: []const u8, a: std.mem.Allocator, name: []const u8) !void {
    try f.frame.queue.push("open", .{ .string = try std.Io.Dir.path.join(a, &.{ root, name }) });
    try f.step();
    try f.frame.queue.push("show_compile_command", .{ .tab = (try tabOf(f, name)).id });
    try f.step();
}

test "ide show compile command: the file's command, or why there is none" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try tmp.dir.writeFile(io, .{ .sub_path = "a.c", .data = "int a;\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "b.c", .data = "int b;\n" });
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    try show(&f, root, a, "a.c");
    try testing.expectEqualStrings("The project has no compile_commands.json", f.frame.status);

    const abs = try std.Io.Dir.cwd().realPathFileAlloc(io, root, a);
    std.mem.replaceScalar(u8, abs, '\\', '/');
    try tmp.dir.writeFile(io, .{ .sub_path = "compile_commands.json", .data = try a.print(
        \\[{{"directory": "{s}", "file": "a.c", "arguments": ["clang", "-DX=1", "-Iinc dir", "-c", "a.c"]}}]
    , .{abs}) });
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    try show(&f, root, a, "a.c");
    try testing.expectEqualStrings("The compile command of a.c is in the Output view", f.frame.status);
    const out = try f.frame.output.buf.slice(a, .{ .min = 0, .max = f.frame.output.buf.len() });
    try testing.expect(std.mem.find(u8, out, "clang -DX=1 \"-Iinc dir\" -c a.c\n") != null);
    try testing.expect(std.mem.find(u8, out, abs) != null);
    try show(&f, root, a, "b.c");
    try testing.expectEqualStrings("compile_commands.json has no entry for b.c", f.frame.status);
}
