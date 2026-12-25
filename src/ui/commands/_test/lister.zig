//! Tests: the commands a lister shows for what was typed, a binding being
//! changed, and the commands that open a lister.

const std = @import("std");
const commands = @import("../__root__.zig");
const core = @import("../../core/__root__.zig");

const testing = std.testing;
const KeyMap = commands.KeyMap;
const Spec = commands.Spec;
const m = core.wm.modifier;

const specs = [_]Spec{
    .{ .name = "hidden", .display_name = "Hidden", .list_in_ui = false },
    .{ .name = "split", .display_name = "Split Panel", .description = "Splits the panel." },
    .{ .name = "close", .display_name = "Close Tab", .search_tags = "remove,kill" },
    .{ .name = "files", .display_name = "Files", .description = "Opens a Files tab.", .filter_tags = "{tab_commands}", .list_in_ui = false },
};

const bindings = [_]KeyMap.Entry{
    .{ .name = "close", .binding = .{ .key = .w, .modifiers = m.ctrl } },
    .{ .name = "split", .binding = .{ .key = .p, .modifiers = m.ctrl } },
};

fn names(arena: std.mem.Allocator, map: *const KeyMap, tag: []const u8, needle: []const u8) ![]const []const u8 {
    const listed = try commands.filter.listed(arena, &specs, map, tag, needle);
    const out = try arena.alloc([]const u8, listed.len);
    for (listed, out) |s, *n| n.* = s.name;
    return out;
}

test "lister: the commands listed match every part of the needle somewhere" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var map: KeyMap = try .fromEntries(testing.allocator, &bindings);
    defer map.deinit();
    try testing.expectEqualDeep(@as([]const []const u8, &.{ "split", "close" }), try names(a, &map, "", ""));
    try testing.expectEqualDeep(@as([]const []const u8, &.{"split"}), try names(a, &map, "", "PANEL spl"));
    try testing.expectEqualDeep(@as([]const []const u8, &.{"split"}), try names(a, &map, "", "splits the"));
    try testing.expectEqualDeep(@as([]const []const u8, &.{"close"}), try names(a, &map, "", "kill"));
    try testing.expectEqualDeep(@as([]const []const u8, &.{"close"}), try names(a, &map, "", "ctrl w"));
    try testing.expectEqualDeep(@as([]const []const u8, &.{}), try names(a, &map, "", "split kill"));
    try testing.expectEqualDeep(@as([]const []const u8, &.{"files"}), try names(a, &map, "tab_commands", ""));
}

test "lister: open_palette and open_tab open it, other commands do not" {
    var l: commands.Lister = .{};
    try testing.expect(!l.run(.{ .name = "split", .regs = .{} }));
    try testing.expect(!l.open);
    try testing.expect(l.run(.{ .name = commands.Lister.open_palette, .regs = .{} }));
    try testing.expect(l.open and l.big_rows and l.filter_tag.len == 0);
    try testing.expect(l.run(.{ .name = commands.Lister.open_tab, .regs = .{} }));
    try testing.expect(l.open and !l.big_rows);
    try testing.expectEqualStrings(commands.Lister.tab_commands, l.filter_tag);
}

const RebindFixture = struct {
    arena: std.heap.ArenaAllocator,
    map: KeyMap,
    rebind: commands.Rebind = .{},
    events: core.EventList = .empty,

    fn init(self: *RebindFixture) !void {
        self.* = .{ .arena = .init(testing.allocator), .map = try .fromEntries(testing.allocator, &bindings) };
    }

    fn deinit(self: *RebindFixture) void {
        self.map.deinit();
        self.arena.deinit();
    }

    fn press(self: *RebindFixture, key: core.wm.Key, modifiers: core.wm.Modifiers) !void {
        self.events = .empty;
        _ = try self.events.push(self.arena.allocator(), .{ .kind = .press, .key = key, .modifiers = modifiers });
        try self.rebind.consume(&self.map, &self.events);
    }

    fn bindingOf(self: *const RebindFixture, name: []const u8) ?commands.Binding {
        for (self.map.entries.items) |e| if (std.mem.eql(u8, e.name, name)) return e.binding;
        return null;
    }
};

test "rebind: the next key becomes the binding; modifiers alone and the mouse are passed over" {
    var f: RebindFixture = undefined;
    try f.init();
    defer f.deinit();
    f.rebind.start("close", 0);
    try f.press(.ctrl, m.ctrl);
    try f.press(.left_mouse_button, 0);
    try testing.expect(f.rebind.active);
    try f.press(.q, m.ctrl | m.shift);
    try testing.expect(!f.rebind.active);
    try testing.expectEqual(commands.Binding{ .key = .q, .modifiers = m.ctrl | m.shift }, f.bindingOf("close"));
    try testing.expectEqual(@as(usize, 0), f.events.count);
}

test "rebind: Escape leaves the binding, Delete removes it, no index adds one" {
    var f: RebindFixture = undefined;
    try f.init();
    defer f.deinit();
    f.rebind.start("close", 0);
    try f.press(.esc, 0);
    try testing.expect(!f.rebind.active);
    try testing.expectEqual(commands.Binding{ .key = .w, .modifiers = m.ctrl }, f.bindingOf("close"));

    f.rebind.start("close", 0);
    try f.press(.delete, 0);
    try testing.expectEqual(@as(?commands.Binding, null), f.bindingOf("close"));

    f.rebind.start("close", null);
    try f.press(.f2, 0);
    try testing.expectEqual(commands.Binding{ .key = .f2 }, f.bindingOf("close"));
    try testing.expectEqual(@as(usize, 2), f.map.entries.items.len);
}

test "lister: items match by their name or their detail, at most as many as asked" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const items = [_]commands.Item{
        .{ .name = "main.zig", .detail = "src", .command = "open", .string = "src/main.zig" },
        .{ .name = "build.zig", .detail = "", .command = "open", .string = "build.zig" },
        .{ .name = "demo", .detail = "C:/work/demo", .command = "open_project", .string = "C:/work/demo" },
    };
    try testing.expectEqual(@as(usize, 3), (try commands.filter.listedItems(a, &items, "", 10)).len);
    try testing.expectEqual(@as(usize, 2), (try commands.filter.listedItems(a, &items, "", 2)).len);
    const zig = try commands.filter.listedItems(a, &items, "zig", 10);
    try testing.expectEqual(@as(usize, 2), zig.len);
    const by_detail = try commands.filter.listedItems(a, &items, "work", 10);
    try testing.expectEqual(@as(usize, 1), by_detail.len);
    try testing.expectEqualStrings("demo", by_detail[0].name);
}
