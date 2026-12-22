//! Tests: shells in pseudo consoles as the window starts them, each a
//! `cmd.exe` that prints and ends, or waits for a line until it is ended.

const std = @import("std");
const terminal_pty = @import("../terminal_pty.zig");
const Pty = @import("../../ide/terminal/Pty.zig");

const testing = std.testing;
const gpa = testing.allocator;

/// Takes the output of `p` until it holds `want`; whether it did in a few seconds.
fn waitFor(p: Pty, out: *std.ArrayList(u8), want: []const u8) !bool {
    for (0..500) |_| {
        try p.take(gpa, out);
        if (std.mem.find(u8, out.items, want) != null) return true;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return false;
}

test "terminal pty: a shell's output, then its exit code once it ended" {
    const st = terminal_pty.starter(&testing.io);
    const p = try st.start(st.ctx, gpa, "cmd.exe /d /c echo riptide-term & exit 3", "", .{ .columns = 40, .rows = 5 }, null);
    defer p.close();
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    try testing.expect(try waitFor(p, &out, "riptide-term"));
    const code = for (0..500) |_| {
        try p.take(gpa, &out);
        if (p.exitCode()) |c| break c;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    } else return error.TestTimedOut;
    try testing.expectEqual(@as(u32, 3), code);
}

test "terminal pty: a line written reaches the shell; closing ends one that still runs" {
    const st = terminal_pty.starter(&testing.io);
    const p = try st.start(st.ctx, gpa, "cmd.exe /d /v:on /c set /p x=? & echo got-!x! & set /p y=?", "", .{ .columns = 40, .rows = 5 }, null);
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    p.resize(.{ .columns = 60, .rows = 10 });
    p.write("yes\r");
    try testing.expect(try waitFor(p, &out, "got-yes"));
    // it waits for a second line, which never comes
    try testing.expectEqual(@as(?u32, null), p.exitCode());
    p.close();
}
