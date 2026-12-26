//! Names offered in the Watch view's edit and Go To Address's, through the
//! window's frame on one of the engine's test programs (#873).

const std = @import("std");
const build_options = @import("build_options");
const views = @import("../watch/views.zig");
const Session = @import("Session.zig");

const testing = std.testing;

fn typeKeys(s: *Session, text: []const u8) !void {
    for (0..text.len) |i| try s.f.typeText(text[i..][0..1]);
}

fn names(s: *Session) []const @import("../../../debug/eval/__root__.zig").complete.Item {
    const o = &s.f.frame.debugger.tables.offers;
    return if (o.open) o.items else &.{};
}

fn watches(s: *Session) []const []const u8 {
    const p = if (s.f.frame.projects.current) |*p| p else return &.{};
    return p.settings.debugging.watches.items;
}

test "ide debugger: names offered while a watch is typed" {
    var s: Session = undefined;
    try s.init(.{ .exe = build_options.returned_exe, .src = build_options.returned_src }, "stop");
    defer s.deinit();
    const f = &s.f;
    try f.frame.queue.push(views.watch_name, .{ .panel = f.frame.tree.focused.id });
    try f.step();
    try f.step();

    // Tab takes the first name in place of what was typed
    try f.key(.down, 0);
    try typeKeys(&s, "1 + rt_to");
    try testing.expect(names(&s).len != 0);
    try testing.expectEqualStrings("rt_total", names(&s)[0].name);
    try f.key(.tab, 0);
    try testing.expectEqual(0, names(&s).len);
    try f.key(.@"return", 0);
    try testing.expectEqual(1, watches(&s).len);
    try testing.expectEqualStrings("1 + rt_total", watches(&s)[0]);

    // Return enters what was typed, or a name gone to
    try typeKeys(&s, "rt_i");
    try testing.expect(names(&s).len != 0);
    try f.key(.@"return", 0);
    try testing.expectEqualStrings("rt_i", watches(&s)[1]);
    try typeKeys(&s, "rt_i");
    const second = try s.arena.allocator().dupe(u8, names(&s)[1].text);
    try f.key(.down, 0);
    try f.key(.down, 0);
    try f.key(.@"return", 0);
    try f.key(.@"return", 0);
    try testing.expectEqualStrings(second, watches(&s)[2]);

    // Escape closes the list, then leaves the edit
    try typeKeys(&s, "rt_i");
    try f.key(.esc, 0);
    try testing.expectEqual(0, names(&s).len);
    try f.key(.esc, 0);
    try testing.expectEqual(3, watches(&s).len);
    try s.kill();
}
