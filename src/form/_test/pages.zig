//! Tests: tab controls on pages of others, and how the controls stack

const std = @import("std");

const Form = @import("../Form.zig");

const pages = Form.pages;
const testing = std.testing;

// a tab control on the second page of another, before it in the table
const nested = [_]Form.Control{
    .{ .kind = .tabs, .name = "inner", .width = 100, .height = 100, .pages = &.{ "A", "B" }, .tab = "outer", .page = 2 },
    .{ .kind = .label, .name = "deep", .width = 10, .height = 10, .tab = "inner", .page = 1 },
    .{ .kind = .tabs, .name = "outer", .width = 200, .height = 200, .pages = &.{ "One", "Two" } },
    .{ .kind = .button, .name = "top", .width = 10, .height = 10, .tab = "outer", .page = 1 },
    .{ .kind = .label, .name = "free", .width = 10, .height = 10 },
};

test "pages: a tab control may be on a page of another, but not of itself" {
    try testing.expectEqual(null, (Form{ .controls = &nested }).problem());
    try testing.expect(pages.within(&nested, 1, 2) and pages.within(&nested, 1, 0) and !pages.within(&nested, 3, 0));
    var looped = nested;
    looped[2].tab = "inner";
    looped[2].page = 1;
    try testing.expect((Form{ .controls = &looped }).problem().? == .page_loop);
    looped[2].tab = "outer";
    try testing.expect((Form{ .controls = &looped }).problem().? == .page_loop);
    var status = nested;
    status[4].kind = .statusbar;
    status[4].tab = "outer";
    status[4].page = 1;
    try testing.expect((Form{ .controls = &status }).problem().? == .on_page);
}

test "pages: each tab control stacks under the controls on its pages" {
    const last = try pages.stack(testing.allocator, &nested);
    defer testing.allocator.free(last);
    try testing.expectEqualSlices(usize, &.{ 4, 3, 1, 0, 2 }, last);
    for (last, 0..) |a, k| for (last[k + 1 ..]) |b| try testing.expect(pages.over(&nested, a, b) and !pages.over(&nested, b, a));
}

test "pages: the group boxes stack under every other control but the tab control they are on a page of" {
    const grouped = [_]Form.Control{
        .{ .kind = .radio, .name = "free", .width = 10, .height = 10 },
        .{ .kind = .tabs, .name = "tabs", .width = 10, .height = 10, .pages = &.{"One"} },
        .{ .kind = .button, .name = "paged", .width = 10, .height = 10, .tab = "tabs", .page = 1 },
        .{ .kind = .groupbox, .name = "around_paged", .width = 10, .height = 10, .tab = "tabs", .page = 1 },
        .{ .kind = .groupbox, .name = "around_free", .width = 10, .height = 10 },
        .{ .kind = .groupbox, .name = "last", .width = 10, .height = 10 },
    };
    const last = try pages.stack(testing.allocator, &grouped);
    defer testing.allocator.free(last);
    try testing.expectEqualSlices(usize, &.{ 2, 0, 3, 1, 5, 4 }, last);
    for (last, 0..) |a, k| for (last[k + 1 ..]) |b| try testing.expect(pages.over(&grouped, a, b) and !pages.over(&grouped, b, a));
}
