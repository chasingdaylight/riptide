//! Tests: the window's events as commands, and the commands as the
//! interface's events.

const std = @import("std");
const commands = @import("../__root__.zig");
const core = @import("../../core/__root__.zig");

const testing = std.testing;
const KeyMap = commands.KeyMap;
const Queue = commands.Queue;
const m = core.wm.modifier;

const bindings = [_]KeyMap.Entry{
    .{ .name = "cancel", .binding = .{ .key = .esc } },
    .{ .name = "accept", .binding = .{ .key = .space } },
    .{ .name = "next_tab", .binding = .{ .key = .tab, .modifiers = m.ctrl } },
};

const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    queue: Queue,
    map: KeyMap,
    events: core.EventList = .empty,

    fn init(self: *Fixture) !void {
        self.* = .{ .arena = .init(testing.allocator), .queue = .init(testing.allocator), .map = try .fromEntries(testing.allocator, &bindings) };
    }

    fn deinit(self: *Fixture) void {
        self.map.deinit();
        self.queue.deinit();
        self.arena.deinit();
    }

    fn push(self: *Fixture, ev: core.Event) !void {
        _ = try self.events.push(self.arena.allocator(), ev);
    }

    /// The names queued, `run_command`'s by the command it runs.
    fn names(self: *Fixture) ![]const []const u8 {
        var out: std.ArrayList([]const u8) = .empty;
        while (self.queue.next()) |c| {
            const name = if (std.mem.eql(u8, c.name, "run_command")) c.regs.cmd_name else c.name;
            try out.append(self.arena.allocator(), try self.arena.allocator().dupe(u8, name));
        }
        return out.items;
    }
};

fn expectNames(expected: []const []const u8, got: []const []const u8) !void {
    try testing.expectEqual(expected.len, got.len);
    for (expected, got) |e, g| try testing.expectEqualStrings(e, g);
}

test "dispatch: a bound press runs its command and drops its text; the rest pass in order" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.push(.{ .kind = .mouse_move, .pos = .{ .x = 1, .y = 2 } });
    try f.push(.{ .kind = .press, .key = .space });
    try f.push(.{ .kind = .text, .string = " " });
    try f.push(.{ .kind = .press, .key = .a });
    try f.push(.{ .kind = .text, .string = "a" });
    try f.push(.{ .kind = .press, .key = .tab, .modifiers = m.ctrl });
    try commands.dispatch.consume(&f.queue, &f.map, &f.events, .{ .panel = 7 }, .{});
    try testing.expectEqual(@as(usize, 0), f.events.count);
    try expectNames(&.{ "wm_event", "accept", "wm_event", "insert_text", "next_tab" }, try f.names());
}

test "dispatch: while text is edited, keys that type text are text" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.push(.{ .kind = .press, .key = .space });
    try f.push(.{ .kind = .text, .string = " " });
    try f.push(.{ .kind = .press, .key = .esc });
    try commands.dispatch.consume(&f.queue, &f.map, &f.events, .{}, .{ .all = false });
    try expectNames(&.{ "wm_event", "insert_text", "cancel" }, try f.names());
}

test "controls: commands become the interface's events, in order" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const a = f.arena.allocator();
    var out: core.EventList = .empty;
    try testing.expect(try commands.controls.run(&out, a, .{ .name = "wm_event", .regs = .{ .event = .{ .kind = .press, .key = .a } } }));
    try testing.expect(try commands.controls.run(&out, a, .{ .name = "cancel" }));
    try testing.expect(try commands.controls.run(&out, a, .{ .name = "move_up" }));
    try testing.expect(try commands.controls.run(&out, a, .{ .name = "select_all" }));
    try testing.expect(try commands.controls.run(&out, a, .{ .name = "insert_text", .regs = .{ .string = "hi" } }));
    try testing.expect(try commands.controls.run(&out, a, .{ .name = "paste" }));
    try testing.expect(!try commands.controls.run(&out, a, .{ .name = "close_tab" }));
    const e = out.nodes.items;
    try testing.expectEqual(@as(usize, 7), e.len);
    try testing.expectEqual(@as(?core.wm.Key, .a), e[0].v.key);
    try testing.expectEqual(@as(?core.ActionSlot, .cancel), e[1].v.slot);
    try testing.expectEqual(core.EventKind.navigate, e[2].v.kind);
    try testing.expectEqual(@as(i32, -1), e[2].v.delta_2s32.y);
    try testing.expect(e[2].v.flags & core.event_flag.secondary != 0);
    try testing.expectEqual(@as(?core.DeltaUnit, .whole), e[3].v.delta_unit);
    try testing.expect(e[4].v.flags & core.event_flag.keep_mark != 0);
    try testing.expectEqualStrings("hi", e[5].v.string);
    try testing.expect(e[6].v.flags & core.event_flag.paste != 0);
}
