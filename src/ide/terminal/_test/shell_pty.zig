//! Tests: shells on pseudo terminals as the window starts them, each a
//! `cmd.exe` that prints and ends, or waits for a line until it is ended.

const std = @import("std");
const sysinfo = @import("builtin");
const build_options = @import("build_options");
const vt = @import("rstd").vt;
const shell_pty = @import("../shell_pty.zig");
const Pty = @import("../Pty.zig");
const input = @import("../input.zig");
const core = @import("../../../ui/core/__root__.zig");

const testing = std.testing;
const gpa = testing.allocator;

fn on(screen: *vt.Screen) Pty.On {
    return .{ .size = .{ .columns = screen.columns, .rows = screen.rows }, .screen = screen };
}

/// Takes the output of `p` until it holds `want`; whether it did in a few seconds.
fn waitFor(p: Pty, out: *std.ArrayList(u8), want: []const u8) !bool {
    for (0..500) |_| {
        try p.take(gpa, out);
        if (std.mem.find(u8, out.items, want) != null) return true;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return false;
}

test "shell pty: a shell's output, then its exit code once it ended" {
    if (sysinfo.target.os.tag != .windows) return error.SkipZigTest;
    var screen: vt.Screen = try .init(gpa, 40, 5, 0);
    defer screen.deinit();
    const base: shell_pty.Base = .{ .io = testing.io };
    const st = shell_pty.starter(&base);
    const p = try st.start(st.ctx, gpa, "cmd.exe /d /c echo riptide-term & exit 3", "", &.{}, on(&screen), null);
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

test "shell pty: a line written reaches the shell; closing ends one that still runs" {
    if (sysinfo.target.os.tag != .windows) return error.SkipZigTest;
    var screen: vt.Screen = try .init(gpa, 40, 5, 0);
    defer screen.deinit();
    const base: shell_pty.Base = .{ .io = testing.io };
    const st = shell_pty.starter(&base);
    const p = try st.start(st.ctx, gpa, "cmd.exe /d /v:on /c set /p x=? & echo got-!x! & set /p y=?", "", &.{}, on(&screen), null);
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    p.resize(.{ .columns = 60, .rows = 10 });
    try p.write("yes\r");
    try testing.expect(try waitFor(p, &out, "got-yes"));
    // it waits for a second line, which never comes
    try testing.expectEqual(@as(?u32, null), p.exitCode());
    p.close();
}

test "shell pty: a large write to a shell that does not read holds up neither the writer nor closing" {
    if (sysinfo.target.os.tag != .windows) return error.SkipZigTest;
    var screen: vt.Screen = try .init(gpa, 40, 5, 0);
    defer screen.deinit();
    const base: shell_pty.Base = .{ .io = testing.io };
    const st = shell_pty.starter(&base);
    // ends by itself after half a minute should the test fail to end it
    const p = try st.start(st.ctx, gpa, "cmd.exe /d /c ping -n 30 127.0.0.1", "", &.{}, on(&screen), null);
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    const big = try gpa.alloc(u8, 8 << 20);
    defer gpa.free(big);
    @memset(big, 'x');
    const t0 = std.Io.Clock.awake.now(testing.io);
    try p.write(big);
    try p.write(big);
    try testing.expect(try waitFor(p, &out, "127.0.0.1"));
    p.close();
    const ms = t0.durationTo(std.Io.Clock.awake.now(testing.io)).toMilliseconds();
    try testing.expect(ms < 10_000);
}

test "shell pty: a shell sees the variables added to the environment" {
    if (sysinfo.target.os.tag != .windows) return error.SkipZigTest;
    var environ = try testing.environ.createMap(gpa);
    defer environ.deinit();
    var screen: vt.Screen = try .init(gpa, 40, 5, 0);
    defer screen.deinit();
    const base: shell_pty.Base = .{ .io = testing.io, .environ = &environ };
    const st = shell_pty.starter(&base);
    const p = try st.start(st.ctx, gpa, "cmd.exe /d /c echo got-%RIPTIDE_TERM_TEST%", "", &.{.{ .name = "RIPTIDE_TERM_TEST", .value = "added" }}, on(&screen), null);
    defer p.close();
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    try testing.expect(try waitFor(p, &out, "got-added"));
}

/// Whether row `r` of the screen that `p`'s host writes into starts with `want`.
fn shows(p: Pty, screen: *const vt.Screen, r: u16, want: []const u8) bool {
    if (p.lock) |l| l.hold();
    defer if (p.lock) |l| l.letGo();
    for (want, screen.row(r)[0..want.len]) |w, cell| if (cell.char != w) return false;
    return true;
}

test "shell pty: on rstd's console server the shell writes into the screen" {
    if (sysinfo.target.os.tag != .windows) return error.SkipZigTest;
    const Wakes = struct {
        fn add(ctx: ?*anyopaque) void {
            const n: *std.atomic.Value(u32) = @ptrCast(@alignCast(ctx.?));
            _ = n.fetchAdd(1, .acq_rel);
        }
    };
    var wakes: std.atomic.Value(u32) = .init(0);
    var environ = try testing.environ.createMap(gpa);
    defer environ.deinit();
    const base: shell_pty.Base = .{ .io = testing.io, .environ = &environ };
    var screen: vt.Screen = try .init(gpa, 40, 5, 0);
    defer screen.deinit();
    const st = shell_pty.starter(&base);
    var with = on(&screen);
    with.host = .server;
    const p = try st.start(st.ctx, gpa, build_options.test_shell_exe, "", &.{.{ .name = "RIPTIDE_TERM_TEST", .value = "added" }}, with, .{ .ctx = &wakes, .func = Wakes.add });
    defer p.close();
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    for (0..500) |_| {
        if (shows(p, &screen, 0, "ready added")) break;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    } else return error.TestTimedOut;
    try testing.expectEqual(1, wakes.load(.acquire));
    try p.take(gpa, &out);
    p.resize(.{ .columns = 60, .rows = 10 });
    try testing.expectEqual(60, screen.columns);
    try p.write("yes\r");
    const code = for (0..500) |_| {
        try p.take(gpa, &out);
        if (p.exitCode()) |c| break c;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    } else return error.TestTimedOut;
    try testing.expectEqual(3, code);
    try testing.expect(shows(p, &screen, 1, "yes") and shows(p, &screen, 2, "got-yes"));
    try testing.expectEqual(0, out.items.len);
}

/// The program on `host` reads keys as Windows gave them to the window.
fn keysReach(host: ?Pty.Host) !void {
    var environ = try testing.environ.createMap(gpa);
    defer environ.deinit();
    const base: shell_pty.Base = .{ .io = testing.io, .environ = &environ };
    var screen: vt.Screen = try .init(gpa, 60, 12, 0);
    defer screen.deinit();
    const st = shell_pty.starter(&base);
    var with = on(&screen);
    with.host = host;
    const p = try st.start(st.ctx, gpa, build_options.test_shell_exe, "", &.{.{ .name = "RIPTIDE_TERM_TEST", .value = "records" }}, with, null);
    defer p.close();
    screen.win32_keys = if (p.lock != null) .always else .asked;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    // the screen shows `want` in its row `r`, and the host asked for records
    const Wait = struct {
        fn row(pty: Pty, s: *vt.Screen, bytes: *std.ArrayList(u8), r: u16, want: []const u8) !void {
            for (0..500) |_| {
                bytes.clearRetainingCapacity();
                try pty.take(gpa, bytes);
                if (pty.lock == null and bytes.items.len != 0) {
                    s.feed(bytes.items);
                    var buf: [vt.Screen.max_replies]u8 = undefined;
                    try pty.write(s.takeReplies(&buf));
                }
                if (s.takesKeyRecords() and shows(pty, s, r, want)) return;
                try testing.io.sleep(.fromMilliseconds(10), .awake);
            }
            std.debug.print("row {d} is not \"{s}\"\n", .{ r, want });
            return error.TestTimedOut;
        }
    };
    try Wait.row(p, &screen, &out, 0, "ready records");
    const m = core.wm.modifier;
    const ctrl: core.wm.NativeKey = .{ .code = 0x11, .scan = 0x1d, .extended = false, .char = 0 };
    const hash: core.wm.NativeKey = .{ .code = 0xbf, .scan = 0x2b, .extended = false, .char = 0x1c };
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var events: core.EventList = .empty;
    for ([_]core.Event{
        .{ .kind = .press, .key = .ctrl, .native = ctrl },
        .{ .kind = .press, .key = .slash, .modifiers = m.ctrl, .native = hash },
        .{ .kind = .release, .key = .slash, .modifiers = m.ctrl, .native = hash },
        .{ .kind = .release, .key = .ctrl, .native = ctrl },
        .{ .kind = .press, .key = .q, .modifiers = m.ctrl | m.alt, .native = .{ .code = 'Q', .scan = 0x10, .extended = false, .char = '@', .right_alt = true } },
        .{ .kind = .text, .string = "@" },
        .{ .kind = .press, .key = .esc, .native = .{ .code = 0x1b, .scan = 1, .extended = false, .char = 0x1b } },
    }) |e| _ = try events.push(arena.allocator(), e);
    var bytes: std.ArrayList(u8) = .empty;
    var seen: input.Seen = .{};
    try input.take(arena.allocator(), &events, &screen, false, &bytes, &seen);
    try p.write(bytes.items);
    for ([_][]const u8{ "17 29 0 1 8.", "191 43 28 1 8.", "191 43 28 0 8.", "17 29 0 0 0.", "81 16 64 1 9.", "27 1 27 1 0." }, 1..) |want, r|
        try Wait.row(p, &screen, &out, @intCast(r), want);
}

test "shell pty: a program reads the window's key records on Microsoft's packaged host" {
    if (sysinfo.target.os.tag != .windows) return error.SkipZigTest;
    try keysReach(null);
}

test "shell pty: a program reads the window's key records on Windows' own host" {
    if (sysinfo.target.os.tag != .windows) return error.SkipZigTest;
    try keysReach(.system);
}

test "shell pty: a program reads the window's key records on rstd's console server" {
    if (sysinfo.target.os.tag != .windows) return error.SkipZigTest;
    try keysReach(.server);
}
