//! Tests: the watch tables' rows and cells from made-up evaluations, and
//! the Watch view's expressions typed, edited and deleted in place, kept in
//! the project (#251), and a boundary between its cells dragged and kept
//! (#351).

const std = @import("std");
const frame_test = @import("../../_test/frame.zig");
const harness = @import("../../../ui/core/_test/harness.zig");
const project = @import("../../../project/__root__.zig");
const eval = @import("../../../debug/eval/__root__.zig");
const Evaluator = @import("../Evaluator.zig");
const collections = @import("../collections.zig");
const frames = @import("../frames.zig");
const views = @import("../watch/views.zig");
const watch_rows = @import("../watch/text_rows.zig");
const Box = @import("../../../ui/__root__.zig").core.Box;

const testing = std.testing;
const Fixture = frame_test.Fixture;

const thread: @import("../../../debug/__root__.zig").engine.Handle = .{ .index = 1, .gen = 1 };

test "ide debugger watch: the watches' rows, their values and errors, and a new row last" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var ev: Evaluator = .init(testing.allocator);
    defer ev.deinit();
    var regs = std.mem.zeroes(frames.RegBlock);
    regs.rsp = 0xabc0;
    const c = try ev.scope(1, .{ .thread = thread, .regs = regs, .watches = &.{ "1 + 2", "nothing_here", "rsp" } });
    var view: eval.viz.View = .init(testing.allocator);
    defer view.deinit();

    const rows = try watch_rows.of(c, a, &view, &ev.rules, "query:watches");
    try testing.expectEqual(@as(usize, 4), rows.len);
    try testing.expectEqualStrings("1 + 2", rows[0].expr);
    try testing.expectEqualStrings("3", rows[0].value);
    try testing.expectEqual(@as(?u64, 0), rows[0].watch);
    try testing.expectEqualStrings("nothing_here", rows[1].expr);
    try testing.expect(rows[1].is_error);
    // the selected frame's register, read through the registers' space, in
    // hexadecimal
    try testing.expectEqualStrings("rsp", rows[2].expr);
    try testing.expectEqualStrings("0xabc0", rows[2].value);
    try testing.expectEqual(@as(?u64, collections.new_row_id), rows[3].watch);
    try testing.expectEqualStrings("", rows[3].expr);

    // a new scope for the same stamp is the same; a new stamp sees the change
    _ = try ev.scope(1, .{ .watches = &.{} });
    try testing.expectEqual(@as(usize, 4), (try watch_rows.of(c, a, &view, &ev.rules, "query:watches")).len);
    _ = try ev.scope(2, .{ .watches = &.{} });
    try testing.expectEqual(@as(usize, 1), (try watch_rows.of(c, a, &view, &ev.rules, "query:watches")).len);
}

test "ide debugger watch: the registers' rows are the frame's" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var ev: Evaluator = .init(testing.allocator);
    defer ev.deinit();
    var regs = std.mem.zeroes(frames.RegBlock);
    regs.rip = 0x1234;
    const c = try ev.scope(1, .{ .thread = thread, .regs = regs });
    var view: eval.viz.View = .init(testing.allocator);
    defer view.deinit();
    const rows = try watch_rows.of(c, a, &view, &ev.rules, "query:registers");
    try testing.expect(rows.len > 16);
    const rip = watch_rows.find(rows, "reg:rip") orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("0x1234", rip.value);
    // with nothing stopped there are none
    _ = try ev.scope(2, .{});
    try testing.expectEqual(@as(usize, 0), (try watch_rows.of(c, a, &view, &ev.rules, "query:registers")).len);
}

fn has(f: *Fixture, string: []const u8) bool {
    const root = f.h.state.rootBox() orelse return false;
    return harness.findString(root, string) != null;
}

fn watches(f: *Fixture) []const []const u8 {
    const p = if (f.frame.projects.current) |*p| p else return &.{};
    return p.settings.debugging.watches.items;
}

test "ide debugger watch: an expression typed in the Watch view, edited, then deleted, kept in the project" {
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
    try f.frame.queue.push(views.watch_name, .{ .panel = f.frame.tree.focused.id });
    try f.step();
    try f.step();

    // the new row taken with Down, typed into (a key at a time, as the
    // window sends them), committed with Return
    try f.key(.down, 0);
    try f.h.push(.{ .kind = .text, .string = "1" });
    try f.h.push(.{ .kind = .text, .string = " + 2" });
    try f.step();
    try f.step();
    try f.key(.@"return", 0);
    try testing.expectEqual(@as(usize, 1), watches(&f).len);
    try testing.expectEqualStrings("1 + 2", watches(&f)[0]);
    try testing.expect(has(&f, "3"));
    // the table leaves the boxes built after it as they were: a tab's title
    // keeps its width
    const files = harness.findString(f.h.state.rootBox() orelse return error.TestUnexpectedResult, "Files") orelse return error.TestUnexpectedResult;
    try testing.expect(files.rect.size().x > 0);
    const text = try tmp.dir.readFileAlloc(io, project.Settings.file_name, a, .limited(1 << 16));
    try testing.expect(std.mem.find(u8, text, "watch_expression") != null);

    // the cursor stays on the new row, below; Up and Return edit the
    // watch with its text selected, so typing replaces it
    try f.key(.up, 0);
    try f.key(.@"return", 0);
    try f.typeText("6 * 7");
    try f.key(.@"return", 0);
    try testing.expectEqualStrings("6 * 7", watches(&f)[0]);
    try testing.expect(has(&f, "42"));

    // Escape leaves an edit unchanged
    try f.key(.@"return", 0);
    try f.typeText("9");
    try f.key(.esc, 0);
    try testing.expectEqualStrings("6 * 7", watches(&f)[0]);

    // Delete takes it out
    try f.key(.delete, 0);
    try testing.expectEqual(@as(usize, 0), watches(&f).len);
    try testing.expect(!has(&f, "42"));
}

test "ide debugger watch: Locals says nothing is stopped" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.frame.queue.push(views.locals_name, .{ .panel = f.frame.tree.focused.id });
    try f.step();
    try f.step();
    try testing.expect(has(&f, "Nothing is stopped."));
}

/// The nearest boundary between a watch table's cells right of `box`, on
/// its row.
fn boundaryRightOf(root: *Box, box: *const Box) ?*Box {
    const y = box.rect.center().y;
    var found: ?*Box = null;
    var it: ?*Box = root;
    while (it) |b| : (it = b.recDfPre(root).next) {
        // a row high, where a panel's edge is as high as the panel
        if (b.hover_cursor != .left_right or b.rect.min.y > y or b.rect.max.y < y or b.rect.center().x < box.rect.min.x) continue;
        if (b.rect.size().y > box.rect.size().y * 2) continue;
        if (found) |prev| if (prev.rect.min.x <= b.rect.min.x) continue;
        found = b;
    }
    return found;
}

test "ide debugger watch: a boundary between cells dragged, kept in the tab for its rows" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = testing.io;
    try f.frame.queue.push("open_project", .{ .string = try arena.allocator().print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    try f.step();
    try f.frame.queue.push(views.watch_name, .{ .panel = f.frame.tree.focused.id });
    try f.step();
    try f.step();
    try f.key(.down, 0);
    try f.h.push(.{ .kind = .text, .string = "1" });
    try f.h.push(.{ .kind = .text, .string = " + 2" });
    try f.step();
    try f.step();
    try f.key(.@"return", 0);
    try testing.expect(has(&f, "3"));

    const root = f.h.state.rootBox() orelse return error.TestUnexpectedResult;
    const expr = harness.findString(root, "1 + 2") orelse return error.TestUnexpectedResult;
    const value_x = (harness.findString(root, "3") orelse return error.TestUnexpectedResult).rect.min.x;
    const edge = boundaryRightOf(root, expr) orelse return error.TestUnexpectedResult;
    const at = edge.rect.center();
    try f.h.moveMouse(at.x, at.y);
    try f.step();
    try f.h.press(.left);
    try f.step();
    try f.h.moveMouse(at.x + 60, at.y);
    try f.step();
    try f.h.release(.left);
    try f.step();
    try f.step();

    // the shares kept for the table's plain rows, the first one wider
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    const kept = tab.setting("normal") orelse return error.TestUnexpectedResult;
    var it = std.mem.tokenizeScalar(u8, kept, ' ');
    const first = try std.fmt.parseFloat(f32, it.next() orelse return error.TestUnexpectedResult);
    const second = try std.fmt.parseFloat(f32, it.next() orelse return error.TestUnexpectedResult);
    try testing.expect(first > 0.35 and @abs(first + second - 1) < 0.001);
    // and the value drawn further right, as the rows are built again
    const moved = harness.findString(f.h.state.rootBox() orelse return error.TestUnexpectedResult, "3") orelse return error.TestUnexpectedResult;
    try testing.expect(moved.rect.min.x > value_x + 30);
}
