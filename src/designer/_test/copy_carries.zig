//! Tests: copies of a group box and of a tab control take along what lies in
//! them, at the same places in the copy, as one step (#761)

const std = @import("std");

const Form = @import("../../form/Form.zig");
const Session = @import("../Session.zig");
const Tied = @import("tied.zig").Tied;
const groups = @import("../../form/groups.zig");
const page_question = @import("../page_question.zig");
const syntax = @import("../../code/syntax.zig");

const testing = std.testing;
const gpa = testing.allocator;

// a box with a radio button and a smaller box with another in it, and a button beside them
const boxed: Form = .{ .title = "Main", .width = 600, .height = 400, .controls = &.{
    .{ .kind = .radio, .name = "first", .x = 20, .y = 30, .width = 80, .height = 20 },
    .{ .kind = .groupbox, .name = "outer", .x = 8, .y = 8, .width = 200, .height = 160 },
    .{ .kind = .groupbox, .name = "inner", .x = 20, .y = 60, .width = 100, .height = 60 },
    .{ .kind = .radio, .name = "second", .x = 30, .y = 80, .width = 80, .height = 20 },
    .{ .kind = .button, .name = "beside", .x = 240, .y = 40, .width = 80, .height = 24 },
} };

// a tab control with a control on each page, a box with a button on the second
const paged: Form = .{ .title = "Main", .width = 600, .height = 400, .controls = &.{
    .{ .kind = .tabs, .name = "book", .x = 8, .y = 8, .width = 240, .height = 200, .pages = &.{ "One", "Two" } },
    .{ .kind = .label, .name = "a", .x = 20, .y = 40, .width = 80, .height = 20, .tab = "book", .page = 1 },
    .{ .kind = .label, .name = "b", .x = 20, .y = 40, .width = 80, .height = 20, .tab = "book", .page = 2 },
    .{ .kind = .groupbox, .name = "box", .x = 20, .y = 70, .width = 120, .height = 80, .tab = "book", .page = 2 },
    .{ .kind = .button, .name = "in_box", .x = 30, .y = 90, .width = 80, .height = 24, .tab = "book", .page = 2 },
} };

/// The last controls of `session` are copies of those at `from`, in their
/// order, moved by `by`, each with a name of its own.
fn expectCopies(session: *const Session, from: []const usize, by: [2]i16) !void {
    const controls = session.controls.items;
    const first = controls.len - from.len;
    for (from, controls[first..], first..) |i, *copy, at| {
        const c = &controls[i];
        try testing.expectEqual(c.kind, copy.kind);
        try testing.expectEqual([2]i16{ c.x + by[0], c.y + by[1] }, [2]i16{ copy.x, copy.y });
        // it lies in the copy of what the first lies in, if that was copied
        const box = groups.container(controls, i) orelse continue;
        const k = std.mem.findScalar(usize, from, box) orelse continue;
        try testing.expectEqual(first + k, groups.container(controls, at));
    }
    try testing.expectEqual(null, session.current().problem());
}

fn expectSelected(session: *const Session, expected: []const usize) !void {
    try testing.expectEqualSlices(usize, expected, session.selection.items.items);
}

test "copy: a group box is duplicated with what lies in it, at any depth, as one step" {
    for ([_]syntax.Language{ .zig, .c }) |language| {
        var tied: Tied = undefined;
        try tied.init(gpa, language, &boxed);
        defer tied.deinit();
        const session = &tied.session;
        try session.selection.only(gpa, 1);
        try session.duplicateSelected();
        try testing.expectEqual(9, session.controls.items.len);
        // right of it, past the button there
        try expectCopies(session, &.{ 0, 1, 2, 3 }, .{ 320, 0 });
        // clear of what is in the original, which stays the original's
        for ([_]?usize{ 1, null, 1, 2, null }, 0..) |box, i| try testing.expectEqual(box, groups.container(session.controls.items, i));
        // the copy of the box alone is selected
        try expectSelected(session, &.{6});
        try testing.expect(try session.undo());
        try testing.expectEqual(5, session.controls.items.len);
        try expectSelected(session, &.{1});
        try testing.expect(!session.canUndo());
        try testing.expect(try session.redo());
        try testing.expectEqual(9, session.controls.items.len);
    }
}

test "copy: the inner box takes its own alone, and goes out of the outer one, which has no room for it" {
    var tied: Tied = undefined;
    try tied.init(gpa, .zig, &boxed);
    defer tied.deinit();
    const session = &tied.session;
    try session.selection.only(gpa, 2);
    try session.duplicateSelected();
    try testing.expectEqual(7, session.controls.items.len);
    try expectCopies(session, &.{ 2, 3 }, .{ 312, 0 });
    try testing.expectEqual(null, groups.container(session.controls.items, 5));
}

test "copy: a control selected with its box is copied once" {
    var tied: Tied = undefined;
    try tied.init(gpa, .zig, &boxed);
    defer tied.deinit();
    const session = &tied.session;
    try session.select(&.{ 3, 1, 0, 4 });
    try session.duplicateSelected();
    try testing.expectEqual(10, session.controls.items.len);
    try expectCopies(session, &.{ 0, 1, 2, 3, 4 }, .{ 0, 168 });
    try expectSelected(session, &.{ 6, 9 });
}

test "copy: a tab control is duplicated with the controls on all its pages" {
    for ([_]syntax.Language{ .zig, .c }) |language| {
        var tied: Tied = undefined;
        try tied.init(gpa, language, &paged);
        defer tied.deinit();
        const session = &tied.session;
        try session.selection.only(gpa, 0);
        try session.duplicateSelected();
        try testing.expectEqual(10, session.controls.items.len);
        try expectCopies(session, &.{ 0, 1, 2, 3, 4 }, .{ 248, 0 });
        const controls = session.controls.items;
        for (controls[1..5], controls[6..]) |*c, *copy| {
            try testing.expectEqualStrings(controls[5].name, copy.tab);
            try testing.expectEqual(c.page, copy.page);
            try testing.expectEqualStrings("book", c.tab);
        }
        // beside the one it was copied from, not on its page, moved over it either
        try testing.expectEqual(0, controls[5].page);
        try testing.expectEqual(null, try page_question.after(gpa, session, session.controls.items[0..5]));
        try session.moveSelected(8, 0);
        try testing.expectEqual(0, session.controls.items[5].page);
        try testing.expect(try session.undo());
        try expectSelected(session, &.{5});
        try testing.expect(try session.undo());
        try testing.expectEqual(5, session.controls.items.len);
        try testing.expect(!session.canUndo());
    }
}

test "copy: a box around a tab control does not go on its page" {
    var session: Session = try .init(gpa, &.{ .width = 600, .height = 400, .controls = &.{
        .{ .kind = .groupbox, .name = "around", .x = 10, .y = 10, .width = 220, .height = 180 },
        .{ .kind = .tabs, .name = "book", .x = 14, .y = 14, .width = 200, .height = 160, .pages = &.{"One"} },
        .{ .kind = .button, .name = "on", .x = 30, .y = 60, .width = 80, .height = 24, .tab = "book", .page = 1 },
    } });
    defer session.deinit();
    try session.selection.only(gpa, 0);
    try session.duplicateSelected();
    try expectCopies(&session, &.{ 0, 1, 2 }, .{ 232, 0 });
    const controls = session.controls.items;
    try testing.expectEqual(0, controls[3].page);
    try testing.expectEqual(0, controls[4].page);
    try testing.expectEqualStrings(controls[4].name, controls[5].tab);
}

test "copy: a box on a page with no room for another goes beside the tab control with what lies in it" {
    var tied: Tied = undefined;
    try tied.init(gpa, .zig, &paged);
    defer tied.deinit();
    const session = &tied.session;
    try session.showPage(0, 2);
    try session.selection.only(gpa, 3);
    try session.duplicateSelected();
    try expectCopies(session, &.{ 3, 4 }, .{ 240, 0 });
    for (session.controls.items[5..]) |*copy| {
        try testing.expectEqualStrings("", copy.tab);
        try testing.expectEqual(0, copy.page);
    }
}

test "copy: a box pasted partly on a tab control keeps its controls with it" {
    var session: Session = try .init(gpa, &.{ .width = 600, .height = 400, .controls = &.{
        .{ .kind = .tabs, .name = "book", .x = 100, .y = 0, .width = 200, .height = 200, .pages = &.{"One"} },
    } });
    defer session.deinit();
    // the box's corner is off the tab control, the button's on it
    try session.paste(&.{
        .{ .kind = .groupbox, .name = "left", .x = 40, .y = 20, .width = 200, .height = 100 },
        .{ .kind = .button, .name = "in_left", .x = 120, .y = 40, .width = 80, .height = 24 },
    });
    for (session.controls.items[1..]) |*c| try testing.expectEqual(0, c.page);
    // and the other way round
    try session.paste(&.{
        .{ .kind = .groupbox, .name = "right", .x = 240, .y = 20, .width = 200, .height = 100 },
        .{ .kind = .button, .name = "in_right", .x = 320, .y = 40, .width = 80, .height = 24 },
    });
    for (session.controls.items[3..]) |*c| {
        try testing.expectEqual(1, c.page);
        try testing.expectEqualStrings("book", c.tab);
    }
    try testing.expectEqual(3, groups.container(session.controls.items, 4));
    try testing.expectEqual(null, session.current().problem());
}

test "copy: a docked box's controls are where docking puts the copy" {
    var session: Session = try .init(gpa, &.{ .width = 600, .height = 400, .controls = &.{
        .{ .kind = .groupbox, .name = "side", .x = 0, .y = 0, .width = 100, .height = 400, .dock = .left },
        .{ .kind = .button, .name = "in_side", .x = 10, .y = 30, .width = 80, .height = 24 },
    } });
    defer session.deinit();
    try session.selection.only(gpa, 0);
    try session.duplicateSelected();
    const controls = session.controls.items;
    try testing.expectEqual([2]i16{ 100, 0 }, [2]i16{ controls[2].x, controls[2].y });
    try testing.expectEqual([2]i16{ 110, 30 }, [2]i16{ controls[3].x, controls[3].y });
}

test "copy: where no place on the form keeps a box's controls apart, the copy is beside it" {
    var session: Session = try .init(gpa, &.{ .width = 200, .height = 200, .controls = &.{
        .{ .kind = .groupbox, .name = "wide", .x = 100, .y = 100, .width = 180, .height = 180 },
        .{ .kind = .button, .name = "far", .x = 250, .y = 250, .width = 20, .height = 20 },
    } });
    defer session.deinit();
    try session.selection.only(gpa, 0);
    try session.duplicateSelected();
    try testing.expectEqual(4, session.controls.items.len);
    try expectCopies(&session, &.{ 0, 1 }, .{ 8, 8 });
}

test "copy: a frame pasted alone goes back around what it was around" {
    var tied: Tied = undefined;
    try tied.init(gpa, .zig, &boxed);
    defer tied.deinit();
    const session = &tied.session;
    try session.selection.only(gpa, 1);
    const cut = try session.selected(gpa, .stay);
    defer gpa.free(cut);
    try session.removeSelected(.stay);
    try session.paste(cut);
    const frame = &session.controls.items[4];
    try testing.expectEqualStrings("outer", frame.name);
    try testing.expectEqual([2]i16{ 8, 8 }, [2]i16{ frame.x, frame.y });
    try testing.expectEqual(4, groups.container(session.controls.items, 0));
}
