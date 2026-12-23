//! Tests: the Agent view's rows of a session: Start buttons without an
//! agent; the prompt, a message with a fenced block as code,
//! its fences left out, a thought folded to its first line and unfolded,
//! a tool call with its location, diff and permission request, the plan.

const std = @import("std");
const rstd = @import("rstd");
const Connection = @import("../Connection.zig");
const Diffs = @import("../Diffs.zig");
const rows = @import("../rows.zig");

const testing = std.testing;
const Allocator = std.mem.Allocator;
const Row = rows.Row;

fn asIs(_: ?*anyopaque, arena: Allocator, line: []const u8, _: bool) Allocator.Error![]const []const u8 {
    return arena.dupe([]const u8, &.{line});
}

fn count(list: []const Row, tag: std.meta.Tag(Row)) usize {
    var n: usize = 0;
    for (list) |r| n += @intFromBool(r == tag);
    return n;
}

test "ide agents acp rows: Start buttons without an agent" {
    var d: Diffs = .init(testing.allocator);
    defer d.deinit();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const list = try rows.build(arena_state.allocator(), null, &d, .{ .func = asIs }, .{ .agents = &.{ "one", "two" }, .failed = "It could not start." });
    try testing.expectEqual(4, list.len);
    try testing.expectEqualStrings("It could not start.", list[1].notice);
    try testing.expectEqualStrings("two", list[3].start);
}

test "ide agents acp rows: messages, a folded thought, a tool call with its diff and question, the plan" {
    const gpa = testing.allocator;
    var c: Connection = .{ .gpa = gpa, .io = testing.io, .process = undefined, .client = .init(gpa), .session = .init(gpa), .info_arena = .init(gpa), .cwd = &.{}, .servers_arena = .init(gpa), .state = .ready };
    defer {
        c.client.deinit();
        c.session.deinit();
        c.info_arena.deinit();
        c.servers_arena.deinit();
    }
    const s = &c.session;
    try s.setId("s");
    try s.prompted("hi");
    try s.apply(.{ .agent_thought = .{ .content = .{ .text = "first thought\n\nsecond" } } });
    try s.apply(.{ .agent_message = .{ .content = .{ .text = "Here:\n```zig\nconst x = 1;\n```\nDone." } } });
    try s.apply(.{ .tool_call = .{ .id = "e", .title = "Edit a.txt", .kind = .edit, .locations = &.{.{ .path = "C:\\p\\a.txt", .line = 1 }}, .content = &.{.{ .diff = .{ .path = "C:\\p\\a.txt", .old_text = "a\n", .new_text = "a\nb\n" } }} } });
    try s.ask(.{ .number = 1 }, .{ .id = "e" }, &.{ .{ .id = "y", .name = "Allow", .kind = .allow_once }, .{ .id = "n", .name = "Reject", .kind = .reject_once } });
    try s.apply(.{ .plan = .{ .content = .{ .items = &.{ .{ .content = "one" }, .{ .content = "two", .status = .completed } } } } });
    var d: Diffs = .init(gpa);
    defer d.deinit();
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const a = arena_state.allocator();

    const list = try rows.build(a, &c, &d, .{ .func = asIs }, .{});
    // the prompt, the thought's first line, the message's three lines
    var texts: std.ArrayList([]const u8) = .empty;
    for (list) |r| switch (r) {
        .text => |t| try texts.append(a, t),
        .md => |m| if (m.line.kind != .gap) {
            try testing.expectEqual(texts.items.len == 1, m.fold);
            try testing.expectEqual(texts.items.len == 3, m.line.kind == .code);
            try texts.append(a, try m.line.text(a));
        },
        else => {},
    };
    try testing.expectEqual(5, texts.items.len);
    try testing.expectEqualStrings("hi", texts.items[0]);
    try testing.expectEqualStrings("first thought", texts.items[1]);
    try testing.expectEqualStrings("const x = 1;", texts.items[3]);
    try testing.expectEqual(1, count(list, .tool));
    try testing.expectEqual(1, count(list, .location));
    try testing.expectEqual(1, count(list, .diff_top));
    try testing.expect(count(list, .diff_line) >= 2);
    try testing.expectEqual(1, count(list, .options));
    try testing.expectEqual(2, count(list, .plan));
    try testing.expectEqual(.prompt, std.meta.activeTag(list[list.len - 1]));
    try testing.expectEqual(.turn, std.meta.activeTag(list[list.len - 3]));

    // the thought unfolded, by its message's index
    const unfolded = try rows.build(a, &c, &d, .{ .func = asIs }, .{ .unfolded = &.{1} });
    try testing.expectEqual(list.len + 2, unfolded.len);
    // a command's terminal, with the end of its output, and one not known
    try s.apply(.{ .tool_call = .{ .id = "t", .content = &.{ .{ .terminal = "term_1" }, .{ .terminal = "term_9" } } } });
    const ran = try rows.build(a, &c, &d, .{ .func = asIs }, .{ .terminals = &.{.{ .id = "term_1", .tab = 7, .command = "zig build", .state = "running", .lines = &.{ "one", "two" } }} });
    try testing.expectEqual(1, count(ran, .terminal));
    var said: std.ArrayList([]const u8) = .empty;
    for (ran) |r| switch (r) {
        .tool_text => |t| try said.append(a, t.line),
        else => {},
    };
    try testing.expectEqualDeep(&[_][]const u8{ "one", "two", "Terminal term_9" }, said.items);
    // a plan in Markdown, a notice, and the slash commands a prompt may mean
    try s.apply(.{ .plan = .{ .id = "p2", .content = .{ .markdown = .{ .text = "# Plan\n```\nzig build\n```", .path = null } } } });
    try s.apply(.{ .notice = .{ .severity = .warning, .title = "Slow today" } });
    try s.apply(.{ .commands = &.{ .{ .name = "plan", .description = "" }, .{ .name = "status", .description = "" } } });
    const more = try rows.build(a, &c, &d, .{ .func = asIs }, .{ .prompt = "/s" });
    try testing.expectEqual(2, count(more, .plan_heading));
    try testing.expect(count(more, .md) > count(ran, .md));
    try testing.expectEqual(1, count(more, .said));
    try testing.expectEqual(1, count(more, .command));
    try testing.expectEqual(1, more[more.len - 2].command);
    // Accept and Reject stand for the first of each
    const asked = s.askedAbout("e") orelse return error.NotAsked;
    try testing.expectEqualStrings("y", (rows.firstOf(asked.options, &.{ .allow_once, .allow_always }) orelse return error.NoOption).id);
    try testing.expect(rows.firstOf(asked.options, &.{.reject_always}) == null);
}
