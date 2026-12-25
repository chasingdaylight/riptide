//! Tests: the keyboard's moves and edits at one cursor and at several,
//! the steps of the history they make, indentation, and copying.

const std = @import("std");
const text = @import("rstd").text;
const core = @import("../../core/__root__.zig");
const editor = @import("../__root__.zig");

const testing = std.testing;
const keys = editor.keys;
const f = core.event_flag;
const Buffer = text.Buffer;
const Event = core.Event;
const Selection = text.Selection;

fn apply(buf: *Buffer, ev: Event) !keys.Result {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var r = try keys.apply(arena.allocator(), buf, &ev, .{});
    if (r.copy) |c| r.copy = try testing.allocator.dupe(u8, c);
    return r;
}

fn typeText(buf: *Buffer, s: []const u8) !void {
    _ = try apply(buf, .{ .kind = .text, .string = s });
}

fn nav(flags: core.EventFlags, unit: core.DeltaUnit, x: i32, y: i32) Event {
    return .{ .kind = .navigate, .flags = flags, .delta_unit = unit, .delta_2s32 = .{ .x = x, .y = y } };
}

fn expectText(buf: *const Buffer, want: []const u8) !void {
    const got = try buf.slice(testing.allocator, .{ .min = 0, .max = buf.len() });
    defer testing.allocator.free(got);
    try testing.expectEqualStrings(want, got);
}

fn cursors(buf: *const Buffer, want: []const u64) !void {
    try testing.expectEqual(want.len, buf.selections.items.len);
    for (buf.selections.items, want) |s, w| {
        try testing.expectEqual(w, s.cursor);
        try testing.expectEqual(w, s.mark);
    }
}

test "editor: typing at several cursors is one step to undo" {
    var buf: Buffer = try .initText(testing.allocator, "ab\ncd\n");
    defer buf.deinit();
    try buf.setSelections(&.{ .at(1), .at(4) }, 0);
    try typeText(&buf, "x");
    try typeText(&buf, "y");
    try expectText(&buf, "axyb\ncxyd\n"); // cspell:ignore axyb ncxyd
    try cursors(&buf, &.{ 3, 8 });
    try testing.expect(try buf.undo());
    try expectText(&buf, "ab\ncd\n");
    try cursors(&buf, &.{ 1, 4 });
    try testing.expect(!try buf.undo());
}

test "editor: a move ends the step that typing makes" {
    var buf: Buffer = try .initText(testing.allocator, "");
    defer buf.deinit();
    try typeText(&buf, "a");
    _ = try apply(&buf, nav(f.pick_select_side | f.zero_delta_on_select, .char, -1, 0));
    try typeText(&buf, "b");
    try expectText(&buf, "ba");
    try testing.expect(try buf.undo());
    try expectText(&buf, "a");
}

test "editor: backspace and delete at several cursors, toward each other" {
    var buf: Buffer = try .initText(testing.allocator, "abcd");
    defer buf.deinit();
    try buf.setSelections(&.{ .at(1), .at(3) }, 0);
    _ = try apply(&buf, .{ .kind = .edit, .flags = f.delete | f.zero_delta_on_select, .delta_unit = .char, .delta_2s32 = .{ .x = -1, .y = 0 } });
    try expectText(&buf, "bd");
    try cursors(&buf, &.{ 0, 1 });
    // two cursors deleting words that overlap delete their union once
    var b2: Buffer = try .initText(testing.allocator, "one two");
    defer b2.deinit();
    try b2.setSelections(&.{ .at(0), .at(1) }, 0);
    _ = try apply(&b2, .{ .kind = .edit, .flags = f.delete | f.zero_delta_on_select, .delta_unit = .word, .delta_2s32 = .{ .x = 1, .y = 0 } });
    try expectText(&b2, " two");
    try cursors(&b2, &.{0});
}

test "editor: a new line keeps the indentation, in the buffer's line endings" {
    var buf: Buffer = try .initText(testing.allocator, "    ab\r\n");
    defer buf.deinit();
    buf.format.line_ending = .crlf;
    try buf.setSelections(&.{.at(5)}, 0);
    try typeText(&buf, "\n");
    try expectText(&buf, "    a\r\n    b\r\n");
    try cursors(&buf, &.{11});
}

test "editor: paste takes the buffer's line endings" {
    var buf: Buffer = try .initText(testing.allocator, "x\r\ny\r\n");
    defer buf.deinit();
    buf.format.line_ending = .crlf;
    try buf.setSelections(&.{.at(1)}, 0);
    _ = try apply(&buf, .{ .kind = .text, .flags = f.paste, .string = "1\n2" });
    try expectText(&buf, "x1\r\n2\r\ny\r\n");
}

test "editor: tab indents at the cursors, or the lines a selection touches" {
    var buf: Buffer = try .initText(testing.allocator, "a\nb\nc");
    defer buf.deinit();
    try buf.setSelections(&.{ .at(0), .at(2) }, 0);
    _ = try apply(&buf, nav(f.secondary, .char, 0, 1));
    try expectText(&buf, "    a\n    b\nc");
    try buf.setSelections(&.{.{ .cursor = 13, .mark = 0 }}, 0);
    _ = try apply(&buf, nav(f.secondary, .char, 0, 1));
    try expectText(&buf, "        a\n        b\n    c");
    _ = try apply(&buf, nav(f.secondary, .char, 0, -1));
    _ = try apply(&buf, nav(f.secondary, .char, 0, -1));
    try expectText(&buf, "a\nb\nc");

    // a level of two spaces comes out two at a time
    var two: Buffer = try .initText(testing.allocator, "    a");
    defer two.deinit();
    try two.setSelections(&.{.{ .cursor = 5, .mark = 0 }}, 0);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    _ = try keys.apply(arena.allocator(), &two, &nav(f.secondary, .char, 0, -1), .{ .indent = "  " });
    try expectText(&two, "  a");
}

test "editor: copy joins the selections by line endings, cut deletes them" {
    var buf: Buffer = try .initText(testing.allocator, "one two three");
    defer buf.deinit();
    try buf.setSelections(&.{ .{ .cursor = 3, .mark = 0 }, .{ .cursor = 13, .mark = 8 } }, 0);
    const c = try apply(&buf, .{ .kind = .edit, .flags = f.copy | f.keep_mark });
    defer if (c.copy) |s| testing.allocator.free(s);
    try testing.expectEqualStrings("one\nthree", c.copy orelse "");
    const x = try apply(&buf, .{ .kind = .edit, .flags = f.copy | f.delete });
    defer if (x.copy) |s| testing.allocator.free(s);
    try expectText(&buf, " two ");
    try cursors(&buf, &.{ 0, 5 });
}

test "editor: moves by character wrap lines, and up and down keep a column" {
    var buf: Buffer = try .initText(testing.allocator, "abcdef\nab\nabcdef");
    defer buf.deinit();
    try buf.setSelections(&.{.at(5)}, 0);
    const down = nav(f.explicit_directional | f.secondary, .char, 0, 1);
    _ = try apply(&buf, down);
    try cursors(&buf, &.{9});
    _ = try apply(&buf, down);
    try cursors(&buf, &.{15});
    _ = try apply(&buf, nav(f.pick_select_side | f.zero_delta_on_select, .char, 1, 0));
    _ = try apply(&buf, nav(f.pick_select_side | f.zero_delta_on_select, .char, 1, 0));
    try cursors(&buf, &.{16});
    try buf.setSelections(&.{.at(6)}, 0);
    _ = try apply(&buf, nav(f.pick_select_side | f.zero_delta_on_select, .char, 1, 0));
    try cursors(&buf, &.{7});
}

test "editor: home goes to the first character, then the line's start" {
    var buf: Buffer = try .initText(testing.allocator, "  ab");
    defer buf.deinit();
    try buf.setSelections(&.{.at(4)}, 0);
    _ = try apply(&buf, nav(0, .line, -1, 0));
    try cursors(&buf, &.{2});
    _ = try apply(&buf, nav(0, .line, -1, 0));
    try cursors(&buf, &.{0});
    _ = try apply(&buf, nav(f.explicit_directional, .word, 1, 0));
    try cursors(&buf, &.{4});
}

test "editor: escape keeps the primary cursor alone" {
    var buf: Buffer = try .initText(testing.allocator, "abc");
    defer buf.deinit();
    try buf.setSelections(&.{ .at(0), .at(2) }, 1);
    _ = try apply(&buf, .{ .kind = .press, .slot = .cancel });
    try cursors(&buf, &.{2});
}

test "editor: a read-only editor moves but does not edit" {
    var buf: Buffer = try .initText(testing.allocator, "abc");
    defer buf.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ev: Event = .{ .kind = .text, .string = "x" };
    _ = try keys.apply(arena.allocator(), &buf, &ev, .{ .read_only = true });
    try expectText(&buf, "abc");
}

test "editor: an emoji of several code points is passed, selected and deleted whole" {
    const family = "\u{1f469}\u{200d}\u{1f469}\u{200d}\u{1f467}";
    const n = family.len;
    var buf: Buffer = try .initText(testing.allocator, "a" ++ family ++ "e\u{301}z\nabcdefgh\n");
    defer buf.deinit();
    try buf.setSelections(&.{.at(1)}, 0);
    _ = try apply(&buf, nav(0, .char, 1, 0));
    try cursors(&buf, &.{1 + n});
    _ = try apply(&buf, nav(0, .char, 1, 0));
    try cursors(&buf, &.{4 + n});
    // a word ends after the whole letter, not before its mark
    _ = try apply(&buf, nav(0, .word, -1, 0));
    try cursors(&buf, &.{1 + n});
    _ = try apply(&buf, nav(0, .char, -1, 0));
    try cursors(&buf, &.{1});
    // the column within it below is one of its sides above
    try buf.setSelections(&.{.at(n + 9)}, 0);
    _ = try apply(&buf, nav(0, .char, 0, -1));
    try testing.expectEqual(buf.primarySelection().cursor, text.clusters.floor(&buf, buf.primarySelection().cursor));

    try buf.setSelections(&.{.at(1)}, 0);
    _ = try apply(&buf, nav(f.keep_mark, .char, 1, 0));
    try testing.expectEqual(Selection{ .mark = 1, .cursor = 1 + n }, buf.primarySelection());
    try buf.setSelections(&.{.at(1 + n)}, 0);
    _ = try apply(&buf, .{ .kind = .edit, .flags = f.delete, .delta_unit = .char, .delta_2s32 = .{ .x = -1, .y = 0 } });
    try expectText(&buf, "ae\u{301}z\nabcdefgh\n");
    _ = try apply(&buf, .{ .kind = .edit, .flags = f.delete, .delta_unit = .char, .delta_2s32 = .{ .x = 1, .y = 0 } });
    try expectText(&buf, "az\nabcdefgh\n");
}
