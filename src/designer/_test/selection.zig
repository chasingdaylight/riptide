const std = @import("std");

const Selection = @import("../Selection.zig");

const gpa = std.testing.allocator;

fn expectItems(selection: *const Selection, expected: []const usize) !void {
    try std.testing.expectEqualSlices(usize, expected, selection.items.items);
}

test "the primary is the control picked last" {
    var selection: Selection = .{};
    defer selection.deinit(gpa);
    try std.testing.expectEqual(null, selection.primary());
    try selection.pick(gpa, 3);
    try selection.pick(gpa, 1);
    try selection.pick(gpa, 2);
    try std.testing.expectEqual(2, selection.primary());
    try std.testing.expectEqual(3, selection.count());
    // picked again: it becomes the primary, and is there once
    try selection.pick(gpa, 3);
    try expectItems(&selection, &.{ 1, 2, 3 });
    try selection.set(gpa, &.{ 4, 0, 4 });
    try expectItems(&selection, &.{ 4, 0 });
    selection.clear();
    try std.testing.expectEqual(0, selection.count());
}

test "toggling adds and removes; the one picked before becomes the primary" {
    var selection: Selection = .{};
    defer selection.deinit(gpa);
    try selection.toggle(gpa, 0);
    try selection.toggle(gpa, 5);
    try std.testing.expectEqual(5, selection.primary());
    try selection.toggle(gpa, 5);
    try std.testing.expectEqual(0, selection.primary());
    try std.testing.expect(!selection.contains(5));
    try selection.toggle(gpa, 0);
    try std.testing.expectEqual(null, selection.primary());
}

test "a click selects alone, keeps a group it lands in, and toggles with a key" {
    var selection: Selection = .{};
    defer selection.deinit(gpa);
    try std.testing.expect(try selection.click(gpa, 0, false));
    try std.testing.expect(try selection.click(gpa, 1, true));
    try std.testing.expect(try selection.click(gpa, 2, true));
    try expectItems(&selection, &.{ 0, 1, 2 });
    // on a member of the group: the group stays, with it as the primary
    try std.testing.expect(try selection.click(gpa, 0, false));
    try expectItems(&selection, &.{ 1, 2, 0 });
    // with Shift or Ctrl on a member: it leaves the group
    try std.testing.expect(!try selection.click(gpa, 2, true));
    try expectItems(&selection, &.{ 1, 0 });
    // on a control outside the group: it alone
    try std.testing.expect(try selection.click(gpa, 3, false));
    try expectItems(&selection, &.{3});
}

test "limiting drops the indices of controls the form does not have" {
    var selection: Selection = .{};
    defer selection.deinit(gpa);
    try selection.set(gpa, &.{ 4, 1, 2 });
    selection.limit(2);
    try expectItems(&selection, &.{1});
}
