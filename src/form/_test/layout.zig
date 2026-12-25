const std = @import("std");

const kinds = @import("../kinds.zig");
const layout = @import("../layout.zig");

const testing = std.testing;
const Anchor = kinds.Anchor;

test "an anchor's sides, and the shortest anchor of them" {
    try testing.expectEqual(Anchor.Sides{ .left = true, .top = true, .right = false, .bottom = false }, (Anchor{}).sides());
    try testing.expectEqual(Anchor.Sides{ .left = false, .top = false, .right = true, .bottom = true }, (Anchor{ .right = true, .bottom = true }).sides());
    try testing.expectEqual(Anchor.Sides{ .left = true, .top = true, .right = true, .bottom = false }, (Anchor{ .left = true, .right = true }).sides());
    try testing.expectEqual(Anchor.Sides{ .left = false, .top = false, .right = false, .bottom = false }, (Anchor{ .none = true }).sides());
    try testing.expectEqual(Anchor.Sides{ .left = true, .top = false, .right = false, .bottom = false }, (Anchor{ .left = true, .none = true }).sides());
    // every set of sides comes back from its anchor
    for (0..16) |n| {
        const s: Anchor.Sides = .{ .left = n & 1 != 0, .top = n & 2 != 0, .right = n & 4 != 0, .bottom = n & 8 != 0 };
        try testing.expectEqual(s, Anchor.of(s).sides());
    }
    try testing.expect(Anchor.of(.{ .left = true, .top = true, .right = false, .bottom = false }).isDefault());
    try testing.expectEqual(Anchor{ .right = true, .bottom = true }, Anchor.of(.{ .left = false, .top = false, .right = true, .bottom = true }));
}

test "anchored: kept, moved, stretched, or kept in proportion" {
    const r: layout.Rect = .{ .x = 10, .y = 20, .width = 30, .height = 40 };
    try testing.expectEqual(r, layout.anchored(r, .{}, 100, 50));
    try testing.expectEqual(layout.Rect{ .x = 110, .y = 70, .width = 30, .height = 40 }, layout.anchored(r, .{ .right = true, .bottom = true }, 100, 50));
    try testing.expectEqual(layout.Rect{ .x = 10, .y = 20, .width = 130, .height = 40 }, layout.anchored(r, .{ .left = true, .right = true }, 100, 50));
    try testing.expectEqual(layout.Rect{ .x = 60, .y = 45, .width = 30, .height = 40 }, layout.anchored(r, .{ .none = true }, 100, 50));
    // a form made smaller than designed stretches nothing below nothing
    try testing.expectEqual(layout.Rect{ .x = 10, .y = 20, .width = 0, .height = 0 }, layout.anchored(r, .{ .left = true, .top = true, .right = true, .bottom = true }, -100, -50));
}

test "docked: each takes its edge of the room left, in turn" {
    var room: layout.Rect = .{ .x = 0, .y = 0, .width = 300, .height = 200 };
    const r: layout.Rect = .{ .x = 50, .y = 50, .width = 40, .height = 30 };
    try testing.expectEqual(r, layout.docked(&room, r, .none));
    try testing.expectEqual(layout.Rect{ .x = 0, .y = 0, .width = 300, .height = 30 }, layout.docked(&room, r, .top));
    try testing.expectEqual(layout.Rect{ .x = 0, .y = 170, .width = 300, .height = 30 }, layout.docked(&room, r, .bottom));
    try testing.expectEqual(layout.Rect{ .x = 0, .y = 30, .width = 40, .height = 140 }, layout.docked(&room, r, .left));
    try testing.expectEqual(layout.Rect{ .x = 260, .y = 30, .width = 40, .height = 140 }, layout.docked(&room, r, .right));
    try testing.expectEqual(layout.Rect{ .x = 40, .y = 30, .width = 220, .height = 140 }, layout.docked(&room, r, .fill));
    // nothing is left after a fill
    try testing.expectEqual(layout.Rect{ .x = 40, .y = 30, .width = 0, .height = 0 }, layout.docked(&room, r, .top));
}
