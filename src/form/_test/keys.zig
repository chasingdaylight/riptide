const std = @import("std");

const keys = @import("../keys.zig");

const testing = std.testing;

fn formatted(buf: []u8, shortcut: keys.Shortcut) ![]const u8 {
    var w: std.Io.Writer = .fixed(buf);
    try keys.format(&w, shortcut);
    return w.buffered();
}

test "a shortcut's text, as a menu shows it, reads back as the shortcut" {
    const cases = [_]struct { keys.Shortcut, []const u8 }{
        .{ .{ .key = .o, .ctrl = true }, "Ctrl+O" },
        .{ .{ .key = .s, .ctrl = true, .shift = true }, "Ctrl+Shift+S" },
        .{ .{ .key = .f5 }, "F5" },
        .{ .{ .key = .d0, .alt = true }, "Alt+0" },
        .{ .{ .key = .delete, .ctrl = true, .alt = true }, "Ctrl+Alt+Del" },
        .{ .{ .key = .plus, .ctrl = true }, "Ctrl++" },
        .{ .{ .key = .page_down }, "PgDn" },
        .{ .{}, "" },
    };
    var buf: [32]u8 = undefined;
    for (cases) |case| {
        try testing.expectEqualStrings(case[1], try formatted(&buf, case[0]));
        try testing.expect((try keys.parse(case[1])).eql(case[0]));
    }
    // in any case, around spaces
    try testing.expect((try keys.parse(" ctrl+shift+s ")).eql(.{ .key = .s, .ctrl = true, .shift = true }));
    try testing.expect((try keys.parse("+")).eql(.{ .key = .plus }));
}

test "what is no shortcut" {
    for ([_][]const u8{ "Ctrl+", "Ctrl", "Meta+A", "Ctrl+AB", "A+B", "F25" }) |text| {
        try testing.expectError(error.BadShortcut, keys.parse(text));
    }
}
