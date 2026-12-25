//! Tests: the arguments of `launch` in each known adapter's words, and a
//! target's extra ones put over them.

const std = @import("std");
const adapters = @import("../adapters.zig");
const breakpoints = @import("../breakpoints.zig");

const testing = std.testing;

test "dap adapters: the names each reads" {
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "C:/llvm/bin/lldb-dap.exe", "stopOnEntry" },
        .{ "lldb-dap-21", "stopOnEntry" },
        .{ "GDB.exe", "stopAtBeginningOfMainSubprogram" },
        .{ "x86_64-w64-mingw32-gdb", "stopAtBeginningOfMainSubprogram" },
        .{ "another", "stopOnEntry" },
    };
    for (cases) |c| try testing.expectEqualStrings(c[1], adapters.namesOf(c[0]).stop_at_entry);
    // RIPTIDE's own is known by its subcommand, whatever the program's name
    try testing.expectEqualStrings("dbgeng", adapters.nameOf(&.{ "C:/x/riptide-2.exe", "dap", "dbgeng", "--symbols", "s" }));
    try testing.expectEqualStrings("zfls", adapters.nameOf(&.{ "C:/x/zfls.exe", "dap" }));
    try testing.expect(adapters.namesOf("dbgeng").new_console and !adapters.namesOf("gdb").new_console);
}

test "dap adapters: launch's arguments, with a target's extra ones" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const l: adapters.Launch = .{
        .program = "a.exe",
        .args = &.{ "x", "y" },
        .cwd = "C:/w",
        .stop_on_entry = true,
        .extra = "{ \"runInTerminal\": false, \"cwd\": \"C:/other\", \"initCommands\": [\"settings list\"] }",
    };
    const v = try adapters.launchArguments(a, adapters.namesOf("lldb-dap"), l, null);
    try testing.expectEqualStrings(
        \\{"program":"a.exe","args":["x","y"],"cwd":"C:/other","stopOnEntry":true,"runInTerminal":false,"initCommands":["settings list"]}
    , try std.json.Stringify.valueAlloc(a, v, .{}));

    for ([_][]const u8{ "[1]", "runInTerminal: false", "{" }) |bad| {
        try testing.expectError(error.BadExtraArguments, adapters.launchArguments(a, adapters.default, .{ .program = "a", .cwd = "", .extra = bad }, null));
    }
    _ = try adapters.launchArguments(a, adapters.default, .{ .program = "a", .cwd = "", .extra = " " }, null);
}

test "dap adapters: the environment lldb-dap is started with, RIPTIDE's own value kept" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var env: std.process.Environ.Map = .init(a);
    try env.put("PATH", "C:/w");
    const got = try adapters.processEnvironment(a, adapters.namesOf("lldb-dap-23"), &env) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(@as(usize, 2), got.len);
    try testing.expectEqualStrings("C:/w", got[0].value);
    try testing.expectEqualStrings("LLDB_USE_LLDB_SERVER", got[1].name);
    try testing.expectEqualStrings("0", got[1].value);
    try testing.expect(try adapters.processEnvironment(a, adapters.namesOf("gdb"), &env) == null);
    try env.put("LLDB_USE_LLDB_SERVER", "1");
    try testing.expect(try adapters.processEnvironment(a, adapters.namesOf("lldb-dap"), &env) == null);
}

test "dap adapters: attach's arguments, the program given where its path is known" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const x = try adapters.attachArguments(a, .{ .process = 7, .program = "C:/w/a.exe" });
    try testing.expectEqualStrings("{\"pid\":7,\"program\":\"C:/w/a.exe\"}", try a.print("{f}", .{std.json.fmt(x, .{})}));
    const y = try adapters.attachArguments(a, .{ .process = 7, .program = "a.exe" });
    try testing.expectEqualStrings("{\"pid\":7}", try a.print("{f}", .{std.json.fmt(y, .{})}));
}

test "dap adapters: a crash dump's arguments, and none for an adapter that opens none" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][2][]const u8{
        .{ "lldb-dap", "{\"coreFile\":\"C:/w/a.dmp\"}" },
        .{ "another", "{\"coreFile\":\"C:/w/a.dmp\"}" },
        .{ "dbgeng", "{\"dumpPath\":\"C:/w/a.dmp\"}" },
    }) |c| {
        const got = try adapters.dumpArguments(a, adapters.namesOf(c[0]).dump, "C:/w/a.dmp");
        try testing.expectEqualStrings(c[1], try a.print("{f}", .{std.json.fmt(got, .{})}));
    }
    try testing.expectError(error.NoCrashDumps, adapters.dumpArguments(a, adapters.namesOf("gdb").dump, "C:/w/a.dmp"));
}

test "dap adapters: hits ignored as each counts them, and a log message where it has them" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const b: breakpoints.Breakpoint = .{ .file = "a.c", .line = 3, .number = 1, .ignore_hits = 4, .log_message = "i is {i}" };
    // gdb ignores so many; lldb-dap stops at the hit of that number
    for ([_][2][]const u8{ .{ "gdb", "4" }, .{ "lldb-dap", "5" } }) |c| {
        const got = try breakpoints.source(.{ .hit_conditional_breakpoints = true, .log_points = true }, adapters.namesOf(c[0]), a, b);
        try testing.expectEqualStrings(c[1], got.hitCondition orelse "");
        try testing.expectEqualStrings("i is {i}", got.logMessage orelse "");
    }
    const none = try breakpoints.source(.{}, adapters.default, a, b);
    try testing.expect(none.hitCondition == null and none.logMessage == null and none.condition == null);
}

test "dap adapters: a target's variables, over the whole environment for gdb" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var inherited: std.process.Environ.Map = .init(a);
    try inherited.put("HOME", "here");
    try inherited.put("Mode", "slow");
    const l: adapters.Launch = .{ .program = "a", .cwd = "", .env = &.{ "MODE=fast=er", "NEW=" } };
    for ([_]struct { []const u8, ?*const std.process.Environ.Map, []const u8 }{
        .{ "lldb-dap", null, "{\"MODE\":\"fast=er\",\"NEW\":\"\"}" },
        .{ "gdb", &inherited, "{\"HOME\":\"here\",\"Mode\":\"fast=er\",\"NEW\":\"\"}" },
    }) |c| {
        const names = adapters.namesOf(c[0]);
        try testing.expectEqual(c[1] != null, names.whole_env);
        const v = try adapters.launchArguments(a, names, l, c[1]);
        const env = v.object.get("env") orelse return error.TestUnexpectedResult;
        try testing.expectEqualStrings(c[2], try a.print("{f}", .{std.json.fmt(env, .{})}));
    }
}
