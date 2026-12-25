//! Tests: the groups of radio buttons and of the arrow keys

const std = @import("std");

const Form = @import("../Form.zig");
const groups = @import("../groups.zig");

const testing = std.testing;

fn radio(name: []const u8, x: i16, y: i16) Form.Control {
    return .{ .kind = .radio, .name = name, .x = x, .y = y, .width = 80, .height = 20 };
}

fn box(name: []const u8, x: i16, y: i16, width: u16, height: u16) Form.Control {
    return .{ .kind = .groupbox, .name = name, .x = x, .y = y, .width = width, .height = height };
}

fn onPage(control: Form.Control, tab: []const u8, page: u16) Form.Control {
    var c = control;
    c.tab = tab;
    c.page = page;
    return c;
}

fn expectGroups(expected: []const usize, controls: []const Form.Control) !void {
    for (expected, 0..) |group, i| try testing.expectEqual(group, groups.of(controls, i));
}

test "groups: a group box makes a group of what its corner takes in, the form another" {
    try expectGroups(&.{ 0, 0, 2, 0, 2, 0, 0 }, &.{
        radio("free_1", 10, 150),
        box("one", 10, 10, 100, 100),
        // the box's own corner is in it, its far edges are not
        radio("first", 10, 10),
        radio("right_of", 110, 20),
        radio("last", 109, 109),
        radio("below", 20, 110),
        box("two", 200, 10, 100, 100),
    });
}

test "groups: the innermost group box decides, whichever row comes first" {
    const outer = box("outer", 10, 10, 200, 200);
    const inner = box("inner", 10, 100, 100, 80);
    const in_outer = radio("in_outer", 20, 30);
    const in_inner = radio("in_inner", 20, 120);
    // the inner box itself lies in the outer
    try expectGroups(&.{ 0, 1, 1, 3 }, &.{ outer, inner, in_outer, in_inner });
    try expectGroups(&.{ 0, 1, 0, 3 }, &.{ inner, outer, in_outer, in_inner });
}

test "groups: each page is a group, and only its own group boxes divide it" {
    const tabs: Form.Control = .{ .kind = .tabs, .name = "tabs", .x = 20, .y = 20, .width = 200, .height = 200, .pages = &.{ "One", "Two" } };
    const other: Form.Control = .{ .kind = .tabs, .name = "other", .x = 300, .y = 20, .width = 200, .height = 200, .pages = &.{"One"} };
    try expectGroups(&.{ 0, 1, 2, 3, 4, 2, 3, 0, 8, 1 }, &.{
        box("around", 10, 10, 220, 220),
        tabs,
        onPage(radio("one_1", 30, 50), "tabs", 1),
        onPage(radio("two_1", 30, 50), "tabs", 2),
        onPage(radio("boxed", 40, 120), "tabs", 1),
        onPage(box("paged", 30, 100, 100, 80), "tabs", 1),
        // over the group box of the first page, but on the second
        onPage(radio("two_2", 40, 120), "tabs", 2),
        other,
        onPage(radio("other_1", 310, 50), "other", 1),
        // on no page, in the group box around the tab control
        radio("under", 15, 222),
    });
}

test "groups: a container lies in the next one out, and the walk ends at the form" {
    const tabs: Form.Control = .{ .kind = .tabs, .name = "tabs", .x = 20, .y = 20, .width = 200, .height = 200, .pages = &.{"One"} };
    const bar: Form.Control = .{ .kind = .statusbar, .name = "bar", .x = 10, .y = 220, .width = 300, .height = 23 };
    const controls = [_]Form.Control{
        box("around", 10, 10, 220, 220),
        tabs,
        onPage(box("paged", 30, 100, 100, 80), "tabs", 1),
        onPage(radio("boxed", 40, 120), "tabs", 1),
        // at the corner of the first, and larger: the first lies in it
        box("larger", 10, 10, 300, 300),
        bar,
    };
    for ([_]?usize{ 4, 0, 1, 2, null, null }, 0..) |expected, i| {
        try testing.expectEqual(expected, groups.container(&controls, i));
    }
}
