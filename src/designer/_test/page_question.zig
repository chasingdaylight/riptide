//! Tests: a tab control added or moved over controls asks whether they go
//! onto its page shown, about those it came over alone; Yes puts them
//! there as one change, No leaves them (#392)

const std = @import("std");

const Design = @import("../Design.zig");
const Session = @import("../Session.zig");
const TiedDesign = @import("tied.zig").TiedDesign;
const page_question = @import("../page_question.zig");

const testing = std.testing;

// a form with a button and a label, and a tab control added over the
// button, which asks once it has pages
fn fixture(t: *TiedDesign) !*Design {
    try t.init(testing.allocator, &.{});
    errdefer t.deinit();
    const d = &t.design;
    _ = try d.session.add(.button, 20, 20);
    _ = try d.session.add(.label, 400, 250);
    _ = try d.session.add(.tabs, 10, 10);
    try d.askPages(&.{});
    try testing.expectEqual(null, d.pages_asked);
    const before = d.session.recorded().controls;
    try d.session.setPages(2, &.{ "General", "More" });
    try d.askPages(before);
    return d;
}

test "page question: an added tab control asks about the controls under it" {
    var t: TiedDesign = undefined;
    const d = try fixture(&t);
    defer t.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const q = d.pages_asked orelse return error.TestNoQuestion;
    try testing.expectEqualSlices(u32, &.{d.session.controls.items[0].id}, q.controls);
    try testing.expectEqual(1, q.page);
    const words = try d.pagesQuestion(arena.allocator()) orelse return error.TestNoWords;
    try testing.expectEqualStrings("Put button1 on page \"General\" of tabs1?", words);
    // Yes puts the button on the page, as one change undone at once
    try d.answerPages(true);
    try testing.expectEqual(null, d.pages_asked);
    const button = &d.session.controls.items[0];
    try testing.expectEqualStrings("tabs1", button.tab);
    try testing.expectEqual(1, button.page);
    try testing.expectEqual(null, d.session.current().problem());
    try testing.expect(try d.session.undo());
    try testing.expectEqual(0, d.session.controls.items[0].page);
    try testing.expectEqual(3, d.session.controls.items.len);
}

test "page question: No leaves the controls under the tab control" {
    var t: TiedDesign = undefined;
    const d = try fixture(&t);
    defer t.deinit();
    try d.answerPages(false);
    try testing.expectEqual(null, d.pages_asked);
    try testing.expectEqual(0, d.session.controls.items[0].page);
    try testing.expect(!d.session.canRedo());
}

test "page question: a move asks only about the controls it came over" {
    var t: TiedDesign = undefined;
    const d = try fixture(&t);
    defer t.deinit();
    try d.answerPages(false);
    const tabs: usize = 2;
    try d.session.selection.only(testing.allocator, tabs);
    // off the button and over the label: the label alone is asked about
    const before = d.session.recorded().controls;
    try d.session.moveSelected(260, 160);
    try d.askPages(before);
    const q = d.pages_asked orelse return error.TestNoQuestion;
    try testing.expectEqualSlices(u32, &.{d.session.controls.items[1].id}, q.controls);
    // a move that comes over nothing new asks nothing
    try d.answerPages(false);
    const again = d.session.recorded().controls;
    try d.session.moveSelected(4, 4);
    try d.askPages(again);
    try testing.expectEqual(null, d.pages_asked);
}

test "page question: the controls asked about must still be under the tab control" {
    var t: TiedDesign = undefined;
    const d = try fixture(&t);
    defer t.deinit();
    // the button moved away before the answer
    try d.session.selection.only(testing.allocator, 0);
    try d.session.moveSelected(400, 0);
    try d.answerPages(true);
    try testing.expectEqual(0, d.session.controls.items[0].page);
}

test "page question: a tab control gone takes its question with it" {
    var t: TiedDesign = undefined;
    const d = try fixture(&t);
    defer t.deinit();
    try testing.expect(d.pages_asked != null);
    try d.session.selection.only(testing.allocator, 2);
    try d.session.removeSelected(.stay);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqual(null, try d.pagesQuestion(arena.allocator()));
}

test "page question: what is not beside the tab control is not asked about" {
    var session: Session = try .init(testing.allocator, &.{ .width = 600, .height = 400 });
    defer session.deinit();
    const outer = try session.add(.tabs, 0, 0);
    try session.setPages(outer, &.{"A"});
    const label = try session.add(.label, 20, 40);
    const bar = try session.add(.statusbar, 0, 0);
    const inner = try session.add(.tabs, 10, 30);
    const controls = session.controls.items;
    // the label is on the outer tab control's page, the inner one too
    try testing.expectEqualStrings("tabs1", controls[label].tab);
    try testing.expectEqualStrings("tabs1", controls[inner].tab);
    try testing.expect(page_question.covers(controls, inner, label));
    try testing.expect(!page_question.covers(controls, inner, outer));
    try testing.expect(!page_question.covers(controls, outer, inner));
    try testing.expect(!page_question.covers(controls, inner, bar));
    try testing.expect(!page_question.covers(controls, inner, inner));
}
