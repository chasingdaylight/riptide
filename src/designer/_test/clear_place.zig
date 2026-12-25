//! Tests: the copy of a group box or a tab control goes clear of the one it
//! was copied from and of the other containers, where the form has room (#809)

const std = @import("std");

const Form = @import("../../form/Form.zig");
const Session = @import("../Session.zig");
const groups = @import("../../form/groups.zig");

const testing = std.testing;
const gpa = testing.allocator;

fn at(session: *const Session, i: usize) [2]i16 {
    const c = &session.controls.items[i];
    return .{ c.x, c.y };
}

fn duplicate(session: *Session, i: usize) !void {
    try session.selection.only(gpa, i);
    try session.duplicateSelected();
}

test "clear place: right of the original, then right of the copy, then below" {
    var session: Session = try .init(gpa, &.{ .width = 340, .height = 240, .controls = &.{
        .{ .kind = .groupbox, .name = "box", .x = 8, .y = 8, .width = 100, .height = 80 },
        .{ .kind = .radio, .name = "in_box", .x = 16, .y = 30, .width = 80, .height = 20 },
    } });
    defer session.deinit();
    const picked = try session.selected(gpa, .with);
    gpa.free(picked);
    for ([_][2]i16{ .{ 112 + 8, 8 }, .{ 224 + 8, 8 }, .{ 8, 88 + 8 } }) |to| {
        try duplicate(&session, 0);
        const n = session.controls.items.len;
        try testing.expectEqual(to, at(&session, n - 2));
        try testing.expectEqual(n - 2, groups.container(session.controls.items, n - 1));
    }
}

test "clear place: a copy stays in the box and on the page it lies in, where there is room" {
    var session: Session = try .init(gpa, &.{
        .width = 600,
        .height = 400,
        .controls = &.{
            .{ .kind = .tabs, .name = "book", .x = 8, .y = 8, .width = 300, .height = 300, .pages = &.{ "One", "Two" } },
            .{ .kind = .groupbox, .name = "outer", .x = 16, .y = 40, .width = 260, .height = 120, .tab = "book", .page = 1 },
            .{ .kind = .groupbox, .name = "inner", .x = 24, .y = 60, .width = 100, .height = 60, .tab = "book", .page = 1 },
            // on the other page, in nobody's way
            .{ .kind = .groupbox, .name = "other", .x = 16, .y = 168, .width = 260, .height = 120, .tab = "book", .page = 2 },
        },
    });
    defer session.deinit();
    try duplicate(&session, 2);
    try testing.expectEqual([2]i16{ 136, 60 }, at(&session, 4));
    try testing.expectEqual(1, groups.container(session.controls.items, 4));
    try duplicate(&session, 1);
    const copy = &session.controls.items[5];
    try testing.expectEqual([2]i16{ 16, 168 }, [2]i16{ copy.x, copy.y });
    try testing.expectEqual(1, copy.page);
    try testing.expectEqualStrings("book", copy.tab);
}

test "clear place: over other controls where there is no room beside them, but never taking one in" {
    var session: Session = try .init(gpa, &.{
        .width = 300,
        .height = 100,
        .controls = &.{
            .{ .kind = .groupbox, .name = "box", .x = 8, .y = 8, .width = 100, .height = 80 },
            // its corner is left of the copy
            .{ .kind = .label, .name = "long", .x = 112, .y = 20, .width = 180, .height = 20 },
        },
    });
    defer session.deinit();
    try duplicate(&session, 0);
    try testing.expectEqual([2]i16{ 120, 8 }, at(&session, 2));
    try testing.expectEqual(null, groups.container(session.controls.items, 1));
}

test "clear place: above the status bar, and as before where the form has no room" {
    const bar: Form.Control = .{ .kind = .statusbar, .name = "bar", .width = 200, .height = 22 };
    for ([_]u16{ 210, 180 }, [_][2]i16{ .{ 8, 96 }, .{ 16, 16 } }) |height, to| {
        var session: Session = try .init(gpa, &.{ .width = 180, .height = height, .controls = &.{
            .{ .kind = .groupbox, .name = "box", .x = 8, .y = 8, .width = 100, .height = 80 },
            bar,
        } });
        defer session.deinit();
        try duplicate(&session, 0);
        try testing.expectEqual(to, at(&session, 2));
    }
}

test "clear place: a paste goes clear of the original moved a little, and stays where nothing is in its way" {
    var session: Session = try .init(gpa, &.{ .width = 600, .height = 400, .controls = &.{
        .{ .kind = .groupbox, .name = "box", .x = 12, .y = 12, .width = 100, .height = 80 },
    } });
    defer session.deinit();
    const box: Form.Control = .{ .kind = .groupbox, .name = "box", .x = 8, .y = 8, .width = 100, .height = 80 };
    try session.paste(&.{box});
    try testing.expectEqual([2]i16{ 120, 8 }, at(&session, 1));
    var elsewhere = box;
    elsewhere.x = 300;
    try session.paste(&.{elsewhere});
    try testing.expectEqual([2]i16{ 300, 8 }, at(&session, 2));
}
