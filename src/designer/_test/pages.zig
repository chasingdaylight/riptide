//! Tests: the pages of tab controls in the designer: a control put on one
//! goes on the page shown, only the page shown is, and the tab control
//! takes the controls on its pages along when it moves, is renamed or goes

const std = @import("std");

const Form = @import("../../form/Form.zig");
const Session = @import("../Session.zig");
const plans = @import("../preview.zig");
const properties = @import("../properties.zig");
const Tied = @import("tied.zig").Tied;

const testing = std.testing;

test "pages: a control put on a tab control goes on the page shown, which alone is shown" {
    var session: Session = try .init(testing.allocator, &.{ .width = 400, .height = 300 });
    defer session.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const tabs = try session.add(.tabs, 0, 0);
    try testing.expectEqual(null, try properties.set(a, &session, .pages, "General | More"));
    try testing.expectEqualStrings("More", session.controls.items[tabs].pages[1]);
    const label = try session.add(.label, 20, 40);
    try testing.expectEqualStrings("tabs1", session.controls.items[label].tab);
    try testing.expectEqual(1, session.controls.items[label].page);
    try session.showPage(tabs, 2);
    try testing.expect(!session.shown(label));
    // what is under the hidden label is the tab control
    const hit = session.hit(25, 45) orelse return error.TestNothingHit;
    try testing.expectEqual(tabs, hit.index);
    const button = try session.add(.button, 20, 40);
    try testing.expectEqual(2, session.controls.items[button].page);
    try session.showPage(tabs, 1);
    try testing.expect(session.shown(label) and !session.shown(button));
    try testing.expectEqual(null, session.current().problem());
    // a page a control is on stays
    try session.selection.only(testing.allocator, tabs);
    try testing.expectEqualStrings("General | More", try properties.value(a, &session, .pages));
    try testing.expect(try properties.set(a, &session, .pages, "General") != null);
    try testing.expect(try properties.set(a, &session, .pages, "General | | More") != null);
    // outside the tab control, on no page
    try session.selection.only(testing.allocator, label);
    try session.moveSelected(300, 0);
    try testing.expectEqual(0, session.controls.items[label].page);
    try testing.expectEqualStrings("", session.controls.items[label].tab);
}

test "pages: a tab control takes the controls on its pages along" {
    var tied: Tied = undefined;
    try tied.init(testing.allocator, .zig, &.{ .width = 400, .height = 300 });
    defer tied.deinit();
    const session = &tied.session;
    const tabs = try session.add(.tabs, 0, 0);
    try session.setPages(tabs, &.{ "A", "B" });
    const first = try session.add(.label, 20, 40);
    try session.showPage(tabs, 2);
    const second = try session.add(.button, 20, 40);
    // moved, on both pages
    const x = session.controls.items[first].x;
    const y = session.controls.items[second].y;
    try session.selection.only(testing.allocator, tabs);
    try session.moveSelected(10, 20);
    try testing.expectEqual(x + 10, session.controls.items[first].x);
    try testing.expectEqual(y + 20, session.controls.items[second].y);
    try testing.expectEqual(1, session.controls.items[first].page);
    // renamed
    try session.rename(tabs, "book");
    try testing.expectEqualStrings("book", session.controls.items[first].tab);
    try testing.expectEqualStrings("book", session.controls.items[second].tab);
    try testing.expectEqual(null, session.current().problem());
    // removed, with them
    try session.selection.only(testing.allocator, tabs);
    try session.removeSelected(.stay);
    try testing.expectEqual(0, session.controls.items.len);
    try testing.expect(try session.undo());
    try testing.expectEqual(3, session.controls.items.len);
}

test "pages: copies of a tab control and the controls on its pages stay on its copy" {
    var session: Session = try .init(testing.allocator, &.{ .width = 400, .height = 300 });
    defer session.deinit();
    const tabs = try session.add(.tabs, 0, 0);
    try session.setPages(tabs, &.{ "A", "B" });
    try session.showPage(tabs, 2);
    _ = try session.add(.label, 20, 40);
    try session.selectAll();
    try session.duplicateSelected();
    const copy = &session.controls.items[3];
    try testing.expectEqualStrings(session.controls.items[2].name, copy.tab);
    try testing.expectEqual(2, copy.page);
    try testing.expectEqual(null, session.current().problem());
}

test "pages: a tab control put on a page of another shows with that page, and goes with it" {
    var session: Session = try .init(testing.allocator, &.{ .width = 400, .height = 300 });
    defer session.deinit();
    const outer = try session.add(.tabs, 0, 0);
    try session.setPages(outer, &.{ "One", "Two" });
    session.controls.items[outer].width = 300;
    session.controls.items[outer].height = 200;
    try session.showPage(outer, 2);
    const inner = try session.add(.tabs, 20, 40);
    try testing.expectEqualStrings(session.controls.items[outer].name, session.controls.items[inner].tab);
    try testing.expectEqual(2, session.controls.items[inner].page);
    try session.setPages(inner, &.{ "A", "B" });
    const deep = try session.add(.label, 30, 70);
    try testing.expectEqualStrings(session.controls.items[inner].name, session.controls.items[deep].tab);
    try testing.expectEqual(null, session.current().problem());
    // stacked over the tab controls, and hit before them
    try testing.expectEqual(deep, (session.hit(32, 72) orelse return error.TestNothingHit).index);
    try testing.expectEqual(inner, (session.hit(22, 42) orelse return error.TestNothingHit).index);
    // the inner page goes when the outer one does
    try session.showPage(outer, 1);
    try testing.expect(!session.shown(inner) and !session.shown(deep));
    try testing.expectEqual(outer, (session.hit(32, 72) orelse return error.TestNothingHit).index);
    // moved along by the outer tab control, keeping their pages
    const x = session.controls.items[deep].x;
    try session.selection.only(testing.allocator, outer);
    try session.moveSelected(8, 0);
    try testing.expectEqual(x + 8, session.controls.items[deep].x);
    try testing.expectEqual(2, session.controls.items[inner].page);
    // never onto a page of itself: the outer one, its corner under the inner one, stays on none
    try session.showPage(outer, 2);
    try session.place(inner, .{ .x = 0, .y = 0, .width = 300, .height = 200 });
    try session.moveSelected(0, 0);
    try testing.expectEqual(0, session.controls.items[outer].page);
    try testing.expectEqual(null, session.current().problem());
    // removed with it
    try session.removeSelected(.stay);
    try testing.expectEqual(0, session.controls.items.len);
}

test "pages: the preview shows a tab control's first page" {
    var session: Session = try .init(testing.allocator, &.{ .width = 400, .height = 300 });
    defer session.deinit();
    const tabs = try session.add(.tabs, 0, 0);
    try session.setPages(tabs, &.{ "A", "B" });
    _ = try session.add(.label, 20, 40);
    try session.showPage(tabs, 2);
    _ = try session.add(.button, 20, 40);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const plan = try plans.plan(arena.allocator(), &session.current(), 96);
    const visible = 0x10000000;
    try testing.expect(plan.children[1].style & visible != 0);
    try testing.expect(plan.children[2].style & visible == 0);
    try testing.expectEqual(0, plan.children[2].tab);
    try testing.expectEqual(2, plan.children[0].pages.len);
}

test "pages: the preview shows a tab control on a later page of another hidden, with its pages" {
    const form: Form = .{ .controls = &.{
        .{ .kind = .tabs, .name = "inner", .width = 100, .height = 100, .pages = &.{ "A", "B" }, .tab = "outer", .page = 2 },
        .{ .kind = .label, .name = "deep", .width = 10, .height = 10, .tab = "inner", .page = 1 },
        .{ .kind = .tabs, .name = "outer", .width = 200, .height = 200, .pages = &.{ "One", "Two" } },
        .{ .kind = .button, .name = "top", .width = 10, .height = 10, .tab = "outer", .page = 1 },
    } };
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const plan = try plans.plan(arena.allocator(), &form, 96);
    const visible = 0x10000000;
    try testing.expect(plan.children[0].style & visible == 0 and plan.children[1].style & visible == 0);
    try testing.expect(plan.children[2].style & visible != 0 and plan.children[3].style & visible != 0);
    // stacked as the standard files stack them
    try testing.expectEqualSlices(usize, &.{ 3, 1, 0, 2 }, plan.stacking);
}
