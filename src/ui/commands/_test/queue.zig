//! Tests: the queue of commands and the table's lookups.

const std = @import("std");
const commands = @import("../__root__.zig");

const testing = std.testing;
const Queue = commands.Queue;
const Spec = commands.Spec;

test "commands: the queue runs in order, those queued while running included" {
    var q: Queue = .init(testing.allocator);
    defer q.deinit();
    var text = "first".*;
    try q.push("a", .{ .string = &text });
    // the queue keeps its own copy
    text[0] = 'x';
    try q.push("b", .{ .panel = 2 });
    try testing.expect(q.pending());
    const a = q.next() orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("a", a.name);
    try testing.expectEqualStrings("first", a.regs.string);
    try q.push("c", .{});
    try testing.expectEqualStrings("b", (q.next() orelse return error.TestUnexpectedResult).name);
    try testing.expectEqualStrings("c", (q.next() orelse return error.TestUnexpectedResult).name);
    try testing.expect(q.next() == null);
    try testing.expect(!q.pending());
}

test "commands: run_command runs the command it names with its parameters" {
    var q: Queue = .init(testing.allocator);
    defer q.deinit();
    try q.push(commands.run_command.name, .{ .cmd_name = "close_tab", .tab = 7 });
    const rc = q.next() orelse return error.TestUnexpectedResult;
    try testing.expect(try commands.run_command.run(&q, rc));
    const c = q.next() orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("close_tab", c.name);
    try testing.expectEqual(@as(u64, 7), c.regs.tab);
    try testing.expectEqualStrings("", c.regs.cmd_name);
    try testing.expect(!try commands.run_command.run(&q, c));
}

test "commands: run_command's command runs before what was queued after it" {
    var q: Queue = .init(testing.allocator);
    defer q.deinit();
    try q.push(commands.run_command.name, .{ .cmd_name = "move_end" });
    try q.push("insert_text", .{ .string = "zzz;" });
    const expected = [_][]const u8{ "move_end", "insert_text" };
    var n: usize = 0;
    while (q.next()) |c| {
        if (try commands.run_command.run(&q, c)) continue;
        try testing.expect(n < expected.len);
        try testing.expectEqualStrings(expected[n], c.name);
        n += 1;
    }
    try testing.expectEqual(expected.len, n);
}

test "commands: a table finds an entry by name and by filter tag" {
    const table = [_]Spec{
        .{ .name = "watch", .display_name = "Watch", .filter_tags = "{tab_commands}" },
        .{ .name = "exit", .display_name = "Exit" },
    };
    try testing.expectEqualStrings("Exit", (Spec.fromName(&table, "exit") orelse return error.TestUnexpectedResult).display_name);
    try testing.expect(Spec.fromName(&table, "none") == null);
    try testing.expect(table[0].hasFilterTag("tab_commands"));
    try testing.expect(!table[1].hasFilterTag("tab_commands"));
}
