//! Tests: a Zig file's folds are marked beside its line numbers; a click
//! on a mark closes the fold, which follows a line added above it and
//! opens when the cursor goes into it. A C file's fold, from RIPTIDE's own
//! query, closes the same way.

const std = @import("std");
const frame_test = @import("frame.zig");
const core = @import("../../ui/core/__root__.zig");
const harness = @import("../../ui/core/_test/harness.zig");
const text_view = @import("../text_view.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

const source =
    \\const a = 1;
    \\fn f() void {
    \\    _ = 1;
    \\    _ = 2;
    \\}
    \\
;

/// The center of the line number of `line`, counted from 1.
fn numberAt(f: *Fixture, line: u64) ?core.PointF32 {
    var buf: [32]u8 = undefined;
    const suffix = std.mem.print(&buf, "##fold_{d}", .{line}) catch return null;
    const b = harness.findSuffix(f.h.state.rootBox() orelse return null, suffix) orelse return null;
    return b.rect.center();
}

test "ide folds: a Zig file's fold closes by its mark, follows an edit, and opens for the cursor" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "z.zig", .data = source });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const path = try arena.allocator().print(".zig-cache/tmp/{s}/z.zig", .{tmp.sub_path});

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open", .{ .string = path });
    for (0..3) |_| try f.step();
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    const st = try f.frame.panel_frame.states.get(text_view.TabState, tab.id);

    const at = numberAt(&f, 2) orelse return error.TestUnexpectedResult;
    try f.h.moveMouse(at.x, at.y);
    try f.step();
    try f.h.press(.left);
    try f.step();
    try f.h.release(.left);
    for (0..2) |_| try f.step();
    try testing.expect(st.ed.closed.has(1));
    try testing.expect(numberAt(&f, 3) == null);

    // a line added above moves the fold, still closed
    try f.h.push(.{ .kind = .press, .key = .@"return" });
    try f.h.push(.{ .kind = .text, .string = "\n" });
    for (0..2) |_| try f.step();
    try testing.expect(st.ed.closed.has(2));
    try testing.expect(numberAt(&f, 4) == null);

    st.ed.goto_line = 4;
    for (0..2) |_| try f.step();
    try testing.expect(!st.ed.closed.has(2));
    try testing.expect(numberAt(&f, 4) != null);
}

test "ide folds: a C file's struct body closes by its mark" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "p.c", .data = "int a;\nstruct point {\n    int x;\n    int y;\n};\nint b;\n" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const path = try arena.allocator().print(".zig-cache/tmp/{s}/p.c", .{tmp.sub_path});

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open", .{ .string = path });
    for (0..3) |_| try f.step();
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    const st = try f.frame.panel_frame.states.get(text_view.TabState, tab.id);
    const at = numberAt(&f, 2) orelse return error.TestUnexpectedResult;
    try f.h.moveMouse(at.x, at.y);
    try f.step();
    try f.h.press(.left);
    try f.step();
    try f.h.release(.left);
    for (0..2) |_| try f.step();
    try testing.expect(st.ed.closed.has(1));
    try testing.expect(numberAt(&f, 3) == null);
    try testing.expect(numberAt(&f, 5) == null);
    try testing.expect(numberAt(&f, 6) != null);
}
