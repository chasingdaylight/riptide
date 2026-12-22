//! Tests: the pages of tab controls in the designer: a control put on one
//! goes on the page shown, only the page shown is, and the tab control
//! takes the controls on its pages along when it moves, is renamed or goes

const std = @import("std");

const Session = @import("../Session.zig");
const plans = @import("../preview.zig");
const properties = @import("../properties.zig");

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
    var session: Session = try .init(testing.allocator, &.{ .width = 400, .height = 300 });
    defer session.deinit();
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
    try session.removeSelected();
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
