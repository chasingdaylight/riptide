//! Tests: a text tab's query searches, finds again, goes to a line,
//! replaces and opens a file by its path.

const std = @import("std");
const frame_test = @import("frame.zig");
const text_view = @import("../text_view.zig");
const core = @import("../../ui/core/__root__.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const m = core.wm.modifier;

fn expectSelected(f: *Fixture, path: []const u8, min: u64, max: u64) !void {
    const d = f.frame.documents.find(path) orelse return error.TestUnexpectedResult;
    const s = d.buf.primarySelection();
    try testing.expectEqual(min, s.range().min);
    try testing.expectEqual(max, s.range().max);
}

fn accept(f: *Fixture) !void {
    try f.h.push(.{ .kind = .press, .key = .@"return" });
    try f.h.push(.{ .kind = .text, .string = "\n" });
    try f.h.push(.{ .kind = .release, .key = .@"return" });
    try f.step();
    try f.step();
}

test "ide query: search, find again, go to a line, replace, open" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "a.txt", .data = "alpha beta\nbeta gamma\nbeta\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "b.txt", .data = "b\n" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = try arena.allocator().print(".zig-cache/tmp/{s}/a.txt", .{tmp.sub_path});
    const b = try arena.allocator().print(".zig-cache/tmp/{s}/b.txt", .{tmp.sub_path});

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open", .{ .string = a });
    for (0..3) |_| try f.step();
    const panel = f.frame.tree.focused;
    const tab = panel.selected_tab orelse return error.TestUnexpectedResult;
    const st = try f.frame.panel_frame.states.get(text_view.TabState, tab.id);

    // search: Return finds the next match, F3 and Shift+F3 again
    try f.key(.f, m.ctrl);
    try testing.expect(st.query.open);
    try f.typeText("beta");
    try accept(&f);
    try expectSelected(&f, a, 6, 10);
    try accept(&f);
    try expectSelected(&f, a, 11, 15);
    try f.key(.f3, 0);
    try expectSelected(&f, a, 22, 26);
    try f.key(.f3, m.shift);
    try expectSelected(&f, a, 11, 15);
    try f.key(.esc, 0);
    try testing.expect(!st.query.open);

    // go to a line
    try f.key(.g, m.ctrl);
    try f.typeText("3");
    try accept(&f);
    try testing.expect(!st.query.open);
    try expectSelected(&f, a, 22, 22);

    // replace: the match selected, then the next; then all
    try f.key(.h, m.ctrl);
    try f.typeText("B");
    try accept(&f);
    try expectSelected(&f, a, 22, 26);
    try accept(&f);
    const d = f.frame.documents.find(a) orelse return error.TestUnexpectedResult;
    const once = try d.buf.slice(arena.allocator(), .{ .min = 0, .max = d.buf.len() });
    try testing.expectEqualStrings("alpha beta\nbeta gamma\nB\n", once);
    try f.key(.esc, 0);
    try f.frame.queue.push("replace_all", .{ .tab = tab.id });
    try f.step();
    const all = try d.buf.slice(arena.allocator(), .{ .min = 0, .max = d.buf.len() });
    try testing.expectEqualStrings("alpha B\nB gamma\nB\n", all);

    // open by a path typed
    try f.key(.o, m.ctrl);
    try testing.expect(st.query.open);
    try f.typeText(b);
    try accept(&f);
    const opened = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(b, opened.expr);
    try testing.expect(!st.query.open);
}
