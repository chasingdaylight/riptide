//! Tests: the line commands act on the focused text tab's file, by their
//! keys and from the queue, each one step of its history, and are not
//! available outside a text tab.

const std = @import("std");
const availability = @import("../availability.zig");
const core = @import("../../ui/core/__root__.zig");
const frame_test = @import("frame.zig");
const text_view = @import("../text_view.zig");
const Availability = @import("../../ui/commands/Availability.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const m = core.wm.modifier;

test "ide lines: move, comment, case and sort in a text tab" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "a.zig", .data = "b\na\nc" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const path = try a.print(".zig-cache/tmp/{s}/a.zig", .{tmp.sub_path});

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    const avail: ?Availability = availability.of(&f.frame);
    try testing.expect(!Availability.of(avail, "toggle_comment").enabled);
    try f.frame.queue.push("open", .{ .string = path });
    for (0..3) |_| try f.step();
    try testing.expect(Availability.of(avail, "toggle_comment").enabled);
    const doc = f.frame.documents.find(path) orelse return error.TestUnexpectedResult;
    const tab = (f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult).id;

    // Alt+Down takes the first line below the second
    try f.key(.down, m.alt);
    try testing.expectEqualStrings("a\nb\nc", try doc.buf.slice(a, .{ .max = doc.buf.len() }));
    try testing.expectEqual(@as(u64, 1), doc.buf.lineOf(doc.buf.primarySelection().cursor));
    try f.key(.u, m.ctrl | m.shift);
    try testing.expectEqualStrings("a\nB\nc", try doc.buf.slice(a, .{ .max = doc.buf.len() }));
    try f.frame.queue.push("toggle_comment", .{ .tab = tab });
    try f.step();
    try testing.expectEqualStrings("a\n// B\nc", try doc.buf.slice(a, .{ .max = doc.buf.len() }));
    try f.frame.queue.push("sort_lines", .{ .tab = tab });
    try f.step();
    try testing.expectEqualStrings("// B\na\nc", try doc.buf.slice(a, .{ .max = doc.buf.len() }));
    // each a step of its own
    for (0..4) |_| try f.key(.z, m.ctrl);
    try testing.expectEqualStrings("b\na\nc", try doc.buf.slice(a, .{ .max = doc.buf.len() }));
    // cursors after "b" and before "a" aligned
    try doc.buf.setSelections(&.{ .at(1), .at(2) }, 0);
    try f.frame.queue.push("align_cursors", .{ .tab = tab });
    try f.step();
    try testing.expectEqualStrings("b\n a\nc", try doc.buf.slice(a, .{ .max = doc.buf.len() }));
}

test "ide lines: Ctrl+/ comments the lines and Ctrl+D copies them in a text tab" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "a.zig", .data = "a\nb" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const path = try a.print(".zig-cache/tmp/{s}/a.zig", .{tmp.sub_path});

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open", .{ .string = path });
    for (0..3) |_| try f.step();
    const doc = f.frame.documents.find(path) orelse return error.TestUnexpectedResult;
    const avail: ?Availability = availability.of(&f.frame);
    try testing.expect(Availability.of(avail, "duplicate").enabled);
    try f.key(.slash, m.ctrl);
    try testing.expectEqualStrings("// a\nb", try doc.buf.slice(a, .{ .max = doc.buf.len() }));
    // the search row stays closed: Ctrl+/ no longer searches backwards
    const st = f.frame.panel_frame.states.find(text_view.TabState, (f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult).id) orelse return error.TestUnexpectedResult;
    try testing.expect(!st.query.open);
    try f.key(.d, m.ctrl);
    try testing.expectEqualStrings("// a\n// a\nb", try doc.buf.slice(a, .{ .max = doc.buf.len() }));
}
