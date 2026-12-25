//! Tests: a panel tree as data and made from it again.

const std = @import("std");
const config = @import("../config.zig");
const Saved = @import("../Saved.zig");
const Tree = @import("../Tree.zig");

const testing = std.testing;

const layout =
    \\window: split_x panels:
    \\{
    \\  0.700000:
    \\  {
    \\    code: { expression: "a.zig", font_size: "12" }
    \\    notes: selected
    \\    selected
    \\  }
    \\  0.300000:
    \\  {
    \\    0.250000: files: selected
    \\    0.750000:
    \\    {
    \\      watch: selected
    \\      output
    \\      tabs_on_bottom
    \\      zoom_root
    \\    }
    \\  }
    \\}
;

fn sample(gpa: std.mem.Allocator) !Tree {
    var tree = try config.read(gpa, layout);
    errdefer tree.deinit();
    // the IDs are not those a new tree would give
    const p = tree.focused;
    tree.closeTab(p.tabs.items[0]);
    _ = try tree.newTab(p, null, "symbols");
    return tree;
}

fn madeAndFreed(gpa: std.mem.Allocator, saved: *const Saved) !void {
    var tree = try saved.make(gpa);
    tree.deinit();
}

test "panels saved: a tree with its IDs, its focus and its zoomed panel" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var old = try sample(testing.allocator);
    defer old.deinit();
    const saved = try Saved.take(a, &old);
    var tree = try saved.make(testing.allocator);
    defer tree.deinit();
    try testing.expectEqualDeep(saved, try Saved.take(a, &tree));
    try testing.expectEqualStrings(try config.write(a, &old), try config.write(a, &tree));
    try testing.expectEqual(old.next_id, tree.next_id);
    try testing.expectEqual(old.focused.id, tree.focused.id);
    try testing.expect(tree.zoom_root != null);
    try testing.expectEqual(old.focused.tabs.items[0].id, tree.focused.tabs.items[0].id);
    try testing.checkAllAllocationFailures(testing.allocator, madeAndFreed, .{&saved});
}

test "panels saved: what is no tree is not made" {
    const twice = [_]Saved.Tab{ .{ .id = 2, .view = "a" }, .{ .id = 2, .view = "b" } };
    for ([_]Saved{
        .{},
        .{ .panels = &.{.{}} },
        .{ .panels = &.{ .{ .id = 1 }, .{ .id = 2, .parent = 1 } } },
        .{ .panels = &.{.{ .id = 1, .tabs = &twice }} },
        .{ .panels = &.{.{ .id = std.math.maxInt(u64) }} },
    }) |s| try testing.expectError(error.BadSaved, s.make(testing.allocator));
}
