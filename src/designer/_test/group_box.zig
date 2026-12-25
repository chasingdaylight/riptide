//! Tests: a group box takes the controls that lie in it along when it is
//! moved, unless its frame alone is dragged, and asks what becomes of them
//! when it goes; each is one step of the history (#755)

const std = @import("std");

const Form = @import("../../form/Form.zig");
const Session = @import("../Session.zig");
const Tied = @import("tied.zig").Tied;
const TiedDesign = @import("tied.zig").TiedDesign;
const properties = @import("../properties.zig");
const remove_question = @import("../remove_question.zig");
const syntax = @import("../../code/syntax.zig");

const testing = std.testing;
const gpa = testing.allocator;

// a box with a radio button and a smaller box with another in it, and a
// button beside them that a move to the right comes over
const boxed: Form = .{ .title = "Main", .width = 600, .height = 400, .controls = &.{
    .{ .kind = .radio, .name = "first", .x = 20, .y = 30, .width = 80, .height = 20 },
    .{ .kind = .groupbox, .name = "outer", .x = 8, .y = 8, .width = 200, .height = 160 },
    .{ .kind = .groupbox, .name = "inner", .x = 20, .y = 60, .width = 100, .height = 60 },
    .{ .kind = .radio, .name = "second", .x = 30, .y = 80, .width = 80, .height = 20 },
    .{ .kind = .button, .name = "beside", .x = 240, .y = 40, .width = 80, .height = 24 },
} };

const outer = 1;
const inner = 2;

fn expectAt(session: *const Session, expected: []const [2]i16) !void {
    try testing.expectEqual(expected.len, session.controls.items.len);
    for (expected, session.controls.items) |at, *c| try testing.expectEqual(at, [2]i16{ c.x, c.y });
}

fn expectSelected(session: *const Session, expected: []const usize) !void {
    try testing.expectEqualSlices(usize, expected, session.selection.items.items);
}

const at_start = [_][2]i16{ .{ 20, 30 }, .{ 8, 8 }, .{ 20, 60 }, .{ 30, 80 }, .{ 240, 40 } };

test "group box: a move takes along what lies in it, at any depth, as one step" {
    for ([_]syntax.Language{ .zig, .c }) |language| {
        var tied: Tied = undefined;
        try tied.init(gpa, language, &boxed);
        defer tied.deinit();
        const session = &tied.session;
        try session.selection.only(gpa, outer);
        try session.moveSelected(4, 8);
        try expectAt(session, &.{ .{ 24, 38 }, .{ 12, 16 }, .{ 24, 68 }, .{ 34, 88 }, .{ 240, 40 } });
        try expectSelected(session, &.{outer});
        // the inner one moved takes its own
        try testing.expect(try session.undo());
        try expectAt(session, &at_start);
        try testing.expect(!session.canUndo());
        try session.selection.only(gpa, inner);
        try session.moveSelected(4, 0);
        try expectAt(session, &.{ .{ 20, 30 }, .{ 8, 8 }, .{ 24, 60 }, .{ 34, 80 }, .{ 240, 40 } });
    }
}

test "group box: a control selected with its box moves once" {
    var tied: Tied = undefined;
    try tied.init(gpa, .zig, &boxed);
    defer tied.deinit();
    const session = &tied.session;
    try session.select(&.{ 0, outer, inner });
    try session.moveSelected(4, 0);
    try expectAt(session, &.{ .{ 24, 30 }, .{ 12, 8 }, .{ 24, 60 }, .{ 34, 80 }, .{ 240, 40 } });
}

test "group box: a drag takes only what lay in it at the start, and the frame alone while asked" {
    var tied: Tied = undefined;
    try tied.init(gpa, .zig, &boxed);
    defer tied.deinit();
    const session = &tied.session;
    try session.selection.only(gpa, outer);
    // over the button beside it, and on past it
    try session.begin();
    var x: i32 = 0;
    while (x < 300) : (x += 20) try session.dragSelected(x, 0, .with);
    try expectAt(session, &.{ .{ 300, 30 }, .{ 288, 8 }, .{ 300, 60 }, .{ 310, 80 }, .{ 240, 40 } });
    // the frame alone: what lay in it is back where it was
    try session.dragSelected(300, 0, .stay);
    try expectAt(session, &.{ .{ 20, 30 }, .{ 308, 8 }, .{ 20, 60 }, .{ 30, 80 }, .{ 240, 40 } });
    // and taken along again
    try session.dragSelected(4, 4, .with);
    try expectAt(session, &.{ .{ 24, 34 }, .{ 12, 12 }, .{ 24, 64 }, .{ 34, 84 }, .{ 240, 40 } });
    try session.dragSelected(200, 4, .stay);
    try session.end();
    try expectAt(session, &.{ .{ 20, 30 }, .{ 208, 12 }, .{ 20, 60 }, .{ 30, 80 }, .{ 240, 40 } });
    // the button lies in it now
    try session.moveSelected(4, 0);
    try expectAt(session, &.{ .{ 20, 30 }, .{ 212, 12 }, .{ 20, 60 }, .{ 30, 80 }, .{ 244, 40 } });
    try testing.expect(try session.undo());
    // the whole drag is one step
    try testing.expect(try session.undo());
    try expectAt(session, &at_start);
    try expectSelected(session, &.{outer});
    try testing.expect(!session.canUndo());
}

test "group box: aligned, spaced or placed by the properties, it takes along what lies in it" {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var tied: Tied = undefined;
    try tied.init(gpa, .zig, &boxed);
    defer tied.deinit();
    const session = &tied.session;
    try session.select(&.{ outer, 4 });
    try session.alignSelected(.tops);
    try expectAt(session, &.{ .{ 20, 62 }, .{ 8, 40 }, .{ 20, 92 }, .{ 30, 112 }, .{ 240, 40 } });
    try testing.expect(try session.undo());
    try expectAt(session, &at_start);
    // one selected with its box goes where it is told, not along
    try session.select(&.{ 0, outer, 4 });
    try session.alignSelected(.tops);
    try expectAt(session, &.{ .{ 20, 40 }, .{ 8, 40 }, .{ 20, 92 }, .{ 30, 112 }, .{ 240, 40 } });
    try testing.expect(try session.undo());
    // the first and the last stay, and what is in the inner box goes with it
    try session.select(&.{ outer, inner, 4 });
    try session.spaceSelected(.across);
    const moved = session.controls.items[inner].x - 20;
    try testing.expect(moved != 0);
    try expectAt(session, &.{ .{ 20, 30 }, .{ 8, 8 }, .{ 20 + moved, 60 }, .{ 30 + moved, 80 }, .{ 240, 40 } });
    try testing.expect(try session.undo());
    try session.selection.only(gpa, outer);
    try testing.expectEqual(null, try properties.set(arena.allocator(), session, .x, "18"));
    try testing.expectEqual(null, try properties.set(arena.allocator(), session, .y, "9"));
    try expectAt(session, &.{ .{ 30, 31 }, .{ 18, 9 }, .{ 30, 61 }, .{ 40, 81 }, .{ 240, 40 } });
    // sized by a handle, the frame alone changes
    try session.place(outer, .{ .x = 8, .y = 8, .width = 210, .height = 161 });
    try expectAt(session, &.{ .{ 30, 31 }, .{ 8, 8 }, .{ 30, 61 }, .{ 40, 81 }, .{ 240, 40 } });
}

test "group box: a docked one stays, and so does what lies in it" {
    var session: Session = try .init(gpa, &boxed);
    defer session.deinit();
    try session.setDock(outer, .left);
    try session.selection.only(gpa, outer);
    try session.moveSelected(4, 4);
    try expectAt(&session, &.{ .{ 20, 30 }, .{ 0, 0 }, .{ 20, 60 }, .{ 30, 80 }, .{ 240, 40 } });
}

test "group box: put on a page, it takes what lies in it there, a tab control too" {
    var session: Session = try .init(gpa, &.{ .width = 800, .height = 400 });
    defer session.deinit();
    const book = try session.add(.tabs, 400, 0);
    session.controls.items[book].width = 390;
    session.controls.items[book].height = 300;
    try session.setPages(book, &.{ "One", "Two" });
    const box = try session.add(.groupbox, 8, 8);
    session.controls.items[box].width = 300;
    session.controls.items[box].height = 200;
    const button = try session.add(.button, 20, 30);
    // at the box's own corner: it must not go on a page of what it carries
    const small = try session.add(.tabs, 8, 8);
    try session.setPages(small, &.{"A"});
    const deep = try session.add(.label, 20, 60);
    try session.commitKept();
    const list = session.controls.items;
    try testing.expectEqualStrings(list[small].name, list[deep].tab);
    try session.selection.only(gpa, box);
    try session.moveSelected(4, 0);
    try testing.expectEqual(0, list[box].page);
    try testing.expectEqual(24, list[button].x);
    try testing.expectEqual(24, list[deep].x);
    // onto the page shown of the other tab control
    try session.showPage(book, 2);
    try session.moveSelected(400, 40);
    for ([_]usize{ box, button, small }) |i| {
        try testing.expectEqualStrings(list[book].name, list[i].tab);
        try testing.expectEqual(2, list[i].page);
    }
    try testing.expectEqualStrings(list[small].name, list[deep].tab);
    try testing.expectEqual(424, list[deep].x);
    try testing.expectEqual(null, session.current().problem());
}

test "group box: gone, its controls go with it or stay, as one step" {
    for ([_]syntax.Language{ .zig, .c }) |language| {
        var tied: Tied = undefined;
        try tied.init(gpa, language, &boxed);
        defer tied.deinit();
        const session = &tied.session;
        try session.selection.only(gpa, outer);
        try session.removeSelected(.with);
        try testing.expectEqual(1, session.controls.items.len);
        try testing.expectEqualStrings("beside", session.controls.items[0].name);
        try testing.expect(try session.undo());
        try expectAt(session, &at_start);
        try expectSelected(session, &.{outer});
        try testing.expect(!session.canUndo());
        try session.removeSelected(.stay);
        try expectAt(session, &.{ .{ 20, 30 }, .{ 20, 60 }, .{ 30, 80 }, .{ 240, 40 } });
        try testing.expect(try session.undo());
        try expectAt(session, &at_start);
        try testing.expect(!session.canUndo());
    }
}

test "group box: the question names the box and counts what would not go by itself" {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var t: TiedDesign = undefined;
    try t.init(gpa, &boxed);
    defer t.deinit();
    const d = &t.design;
    const session = &d.session;
    try session.selection.only(gpa, outer);
    try testing.expect(try d.askRemove(.delete));
    try testing.expect(d.asking());
    try testing.expectEqualStrings("Delete the 3 controls in outer with it?", try remove_question.words(arena, session, .delete) orelse return error.TestNoWords);
    d.remove_asked = null;
    try session.selection.only(gpa, inner);
    try testing.expectEqualStrings("Cut the control in inner with it?", try remove_question.words(arena, session, .cut) orelse return error.TestNoWords);
    // the inner box is selected itself
    try session.select(&.{ outer, inner });
    try testing.expectEqualStrings("Delete the 2 controls in the group boxes with them?", try remove_question.words(arena, session, .delete) orelse return error.TestNoWords);
    // nothing left to ask: all selected, no box, or an empty one
    try session.selectAll();
    try testing.expect(!try d.askRemove(.delete));
    try session.selection.only(gpa, 4);
    try testing.expect(!try d.askRemove(.delete));
    try session.selection.only(gpa, inner);
    try session.begin();
    try session.dragSelected(200, 100, .stay);
    try session.end();
    try testing.expect(!try d.askRemove(.delete));
    try testing.expect(!d.asking());
}
