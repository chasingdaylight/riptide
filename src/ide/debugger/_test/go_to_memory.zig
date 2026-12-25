//! Tests: Go To Memory's address of an expression over a made-up process,
//! and the command opening the Memory view on the whole process (#377).

const std = @import("std");
const eval = @import("../../../debug/eval/__root__.zig");
const frame_test = @import("../../_test/frame.zig");
const made_up = @import("made_up_memory.zig");
const go_to = @import("../memory/go_to.zig");
const view = @import("../memory/view.zig");

const testing = std.testing;
const base = made_up.base;

test "ide debugger go to memory: a variable's address, a pointer's value, a number" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var mem: made_up.Memory = .{};
    std.mem.writeInt(u64, mem.bytes[0x10..0x18], base + 0x20, .little);
    var c: eval.Ctx = .init(testing.allocator);
    defer c.deinit();
    try mem.scope(&c, a);
    try testing.expectEqual(@as(?u64, base + 0x10), try go_to.addressOf(&c, "*((int32 *)0x1010)"));
    try testing.expectEqual(@as(?u64, base + 0x20), try go_to.addressOf(&c, "*(((int32 *) *)0x1010)"));
    try testing.expectEqual(@as(?u64, 0x1234), try go_to.addressOf(&c, "0x1234"));
    try testing.expectEqual(@as(?u64, null), try go_to.addressOf(&c, "nothing_here"));
}

test "ide debugger go to memory: the Memory view opened on the whole process, or a word without an expression" {
    var f: frame_test.Fixture = undefined;
    try f.init();
    defer f.deinit();
    try go_to.run(&f.frame, .{});
    try testing.expectEqualStrings("Go To Memory needs an expression", f.frame.status);
    try f.frame.queue.push(view.name, .{ .panel = f.frame.tree.focused.id });
    try f.step();
    const opened = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try f.frame.tree.setTabExpr(opened, "0x1000");
    try go_to.run(&f.frame, .{ .string = "0x1010" });
    const t = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expectEqual(opened, t);
    try testing.expectEqualStrings(view.name, t.view);
    try testing.expectEqualStrings("", t.expr);
    try f.step();

    // with none open, beside Watch in the debugger's column
    f.frame.tree.closeTab(t);
    try go_to.run(&f.frame, .{ .string = "0x1010" });
    try testing.expectEqualStrings(view.name, f.shownBeside("watch") orelse "");
}
