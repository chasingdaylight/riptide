//! Tests: Shift with a click on a breakpoint in the margin turns it off and
//! on, kept in the project; a click on an empty row of the priority margin
//! runs to its line, which with no target to start says so and leaves
//! nothing to run to; the run's line marked in the priority margin (#330).

const std = @import("std");
const frame_test = @import("../../_test/frame.zig");
const margins = @import("../margins.zig");
const ui = @import("../../../ui/__root__.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const Click = ui.editor.debug_margins.Click;

test "ide debugger margins: Shift and a click turn a breakpoint off and on; a priority click runs to its line" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try tmp.dir.writeFile(io, .{ .sub_path = "main.c", .data = "int main(void) {\n  int x = 1;\n  return x;\n}\n" });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    const path = try a.print("{s}/main.c", .{root});
    const p = try f.frame.projects.get(io);
    _ = try p.toggleBreakpoint(io, try p.pathOf(a, "main.c"), 2, 1);
    const bps = &p.settings.debugging.breakpoints;

    // Shift and a click on the breakpoint: off, then on again
    var shown = try margins.marks(&f.frame, a, path);
    try testing.expectEqual(@as(usize, 1), shown.len);
    try margins.clicked(&f.frame, a, path, .{ .line = 1, .priority = false, .mark = 0, .shift = true }, shown);
    try testing.expect(!bps.items[0].enabled);
    shown = try margins.marks(&f.frame, a, path);
    try testing.expect(shown[0].disabled);
    try margins.clicked(&f.frame, a, path, .{ .line = 1, .priority = false, .mark = 0, .shift = true }, shown);
    try testing.expect(bps.items[0].enabled);
    try testing.expectEqual(@as(usize, 1), bps.items.len);

    // the run to a line is marked until it ends
    try f.frame.debugger.setRunTo(try p.pathOf(a, "main.c"), 3);
    shown = try margins.marks(&f.frame, a, path);
    try testing.expect(shown.len == 2 and shown[1].kind == .run_to and shown[1].line == 2);

    // a click on an empty row of the priority margin: no target to start
    try margins.clicked(&f.frame, a, path, .{ .line = 2, .priority = true }, shown);
    for (0..2) |_| try f.step();
    try testing.expect(std.mem.startsWith(u8, f.frame.status, "No target to run"));
    try testing.expectEqual(@as(u32, 0), f.frame.debugger.run_to_line);
    try testing.expectEqual(@as(usize, 1), (try margins.marks(&f.frame, a, path)).len);
}
