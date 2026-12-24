//! Tests: the bytes under the mouse lit in the other views, from a watch
//! cell and from the Memory view, and the ranges the debuggee names marked
//! in Memory (#377).

const std = @import("std");
const eval = @import("../../../debug/eval/__root__.zig");
const engine = @import("../../../debug/__root__.zig").engine;
const made_up = @import("made_up_memory.zig");
const annotations = @import("../memory/annotations.zig");
const cells = @import("../watch/cells.zig");
const RichHover = @import("../RichHover.zig");

const testing = std.testing;
const base = made_up.base;

test "ide debugger rich hover: a span is the next frame's, for the other tabs and its space alone" {
    var h: RichHover = .{};
    try testing.expect(!h.endFrame());
    h.next = .{ .space = made_up.space, .range = .{ .min = base, .max = base + 4 }, .tab = 1 };
    try testing.expect(!h.lights(2, made_up.space, .{ .min = base, .max = base + 1 }));
    try testing.expect(h.endFrame());
    try testing.expect(h.lights(2, made_up.space, .{ .min = base + 3, .max = base + 8 }));
    try testing.expect(!h.lights(2, made_up.space, .{ .min = base + 4, .max = base + 8 }));
    try testing.expect(!h.lights(2, made_up.space, .{ .min = base + 2, .max = base + 2 }));
    try testing.expect(!h.lights(1, made_up.space, .{ .min = base, .max = base + 1 }));
    try testing.expect(!h.lights(2, .{}, .{ .min = base, .max = base + 1 }));
    // the same span again asks for no frame; none does, once
    h.next = h.now;
    try testing.expect(!h.endFrame());
    try testing.expect(h.endFrame());
    try testing.expect(!h.endFrame());
}

test "ide debugger rich hover: a cell's bytes are its value's place, at most 64" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var mem: made_up.Memory = .{};
    var c: eval.Ctx = .init(testing.allocator);
    defer c.deinit();
    try mem.scope(&c, a);
    var cell: cells.Cell = .{ .eval = try eval.bundles.evalFromString(&c, "*((int32 *)0x1010)") };
    const r = cells.bytesOf(&c, &cell) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(base + 0x10, r.min);
    try testing.expectEqual(base + 0x14, r.max);
    cell.flags = .{ .expr = true };
    try testing.expect(cells.bytesOf(&c, &cell) == null);
    var big: cells.Cell = .{ .eval = cell.eval };
    big.eval.irtree.type_key = try eval.types.keys.cons(&c, .{ .kind = .array, .direct_key = cell.eval.irtree.type_key, .count = 100 });
    try testing.expectEqual(@as(u64, 64), (cells.bytesOf(&c, &big) orelse return error.TestUnexpectedResult).len());
    // a value that is in no memory
    const sum: cells.Cell = .{ .eval = try eval.bundles.evalFromString(&c, "1 + 2") };
    try testing.expect(cells.bytesOf(&c, &sum) == null);
}

test "ide debugger rich hover: the ranges the debuggee names are marked over their bytes" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var store: engine.entities.Store = try .init(testing.allocator);
    defer store.deinit();
    const p = try store.alloc(store.root, .process, .x64, .{ .index = 1, .gen = 1 }, 1);
    for ([_][]const u8{ "pool", "far" }, [_]u64{ base + 8, base + 0x1000 }) |name, lo| {
        const note = try store.alloc(p, .address_range_annotation, .null, .zero, 0);
        note.vaddr_range = .{ .min = lo, .max = lo + 8 };
        try store.equipString(note, name);
    }
    var marks = try annotations.Marks.init(a, .{ .min = base, .max = base + 0x40 });
    try annotations.addDebuggee(&marks, a, p);
    try testing.expectEqual(@as(usize, 1), marks.list.items.len);
    try testing.expectEqualStrings("pool", (marks.last(base + 8) orelse return error.TestUnexpectedResult).name);
    try testing.expect(marks.last(base + 16) == null);
}
