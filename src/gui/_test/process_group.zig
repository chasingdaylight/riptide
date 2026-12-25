//! Tests: a process stopped through its job (rstd tests that the job ends
//! the processes in it).

const std = @import("std");
const project = @import("../../project/__root__.zig");
const process_group = @import("../process_group.zig");

const testing = std.testing;
const Io = std.Io;

test "process group: a process stopped in its job ends at once" {
    const io = testing.io;
    // cmd starts ping, which would run for half a minute
    const argv = [_][]const u8{ "cmd.exe", "/c", "ping -n 30 127.0.0.1 && echo done" };
    const p = try project.Process.start(testing.allocator, io, &argv, .{ .group = process_group.group });
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(testing.allocator);
    // the first reply shows that it runs
    var seen = false;
    for (0..500) |_| {
        _ = try p.take(testing.allocator, &out);
        if (std.mem.find(u8, out.items, "127.0.0.1") != null) {
            seen = true;
            break;
        }
        try (Io.Clock.Duration{ .raw = .fromMilliseconds(20), .clock = .awake }).sleep(io);
    }
    try testing.expect(seen);
    const start = Io.Clock.awake.now(io);
    p.stop();
    var end: ?project.Process.End = null;
    for (0..500) |_| {
        end = try p.take(testing.allocator, &out);
        if (end != null) break;
        try (Io.Clock.Duration{ .raw = .fromMilliseconds(20), .clock = .awake }).sleep(io);
    }
    p.finish();
    const e = end orelse return error.TestUnexpectedResult;
    try testing.expect(e == .stopped);
    // well before ping would have ended, and cmd never went on to echo
    try testing.expect(start.durationTo(Io.Clock.awake.now(io)).toSeconds() < 10);
    try testing.expect(std.mem.find(u8, out.items, "done") == null);
}

test "process group: a process that writes nothing ends at once when stopped" {
    const io = testing.io;
    // findstr reads ping's lines for half a minute and matches none
    const argv = [_][]const u8{ "cmd.exe", "/c", "ping -n 30 127.0.0.1 | findstr NOMATCH" };
    const p = try project.Process.start(testing.allocator, io, &argv, .{ .group = process_group.group });
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(testing.allocator);
    try (Io.Clock.Duration{ .raw = .fromMilliseconds(500), .clock = .awake }).sleep(io);
    const start = Io.Clock.awake.now(io);
    p.stop();
    var end: ?project.Process.End = null;
    for (0..500) |_| {
        end = try p.take(testing.allocator, &out);
        if (end != null) break;
        try (Io.Clock.Duration{ .raw = .fromMilliseconds(20), .clock = .awake }).sleep(io);
    }
    p.finish();
    const e = end orelse return error.TestUnexpectedResult;
    try testing.expect(e == .stopped);
    try testing.expect(start.durationTo(Io.Clock.awake.now(io)).toSeconds() < 10);
}

test "process group: output and error output come in the order they are written" {
    const io = testing.io;
    const argv = [_][]const u8{ "cmd.exe", "/c", "(echo one>&2)& (echo two)& (echo three>&2)& (echo four)& exit 5" };
    for ([_]bool{ false, true }) |apart| {
        const p = try project.Process.start(testing.allocator, io, &argv, .{ .group = process_group.group, .split_errors = apart });
        defer p.finish();
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(testing.allocator);
        var errors: std.ArrayList(u8) = .empty;
        defer errors.deinit(testing.allocator);
        const end = for (0..500) |_| {
            if (try p.take(testing.allocator, &out)) |e| break e;
            try (Io.Clock.Duration{ .raw = .fromMilliseconds(20), .clock = .awake }).sleep(io);
        } else return error.TestUnexpectedResult;
        _ = try p.take(testing.allocator, &out);
        try p.takeErrors(testing.allocator, &errors);
        try testing.expectEqual(project.Process.End{ .exited = 5 }, end);
        try testing.expectEqualStrings(if (apart) "two\r\nfour\r\n" else "one\r\ntwo\r\nthree\r\nfour\r\n", out.items);
        try testing.expectEqualStrings(if (apart) "one\r\nthree\r\n" else "", errors.items);
    }
}
