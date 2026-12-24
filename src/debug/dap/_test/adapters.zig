//! Tests: the arguments of `launch` in each known adapter's words, and a
//! target's extra ones put over them.

// cspell:ignore cppdbg cppvsdbg vsdbg

const std = @import("std");
const adapters = @import("../adapters.zig");

const testing = std.testing;

test "dap adapters: the names each reads" {
    const cases = [_]struct { []const u8, []const u8, []const u8, []const u8 }{
        .{ "C:/llvm/bin/lldb-dap.exe", "stopOnEntry", "pid", "" },
        .{ "lldb-dap-21", "stopOnEntry", "pid", "" },
        .{ "GDB.exe", "stopAtBeginningOfMainSubprogram", "pid", "" },
        .{ "x86_64-w64-mingw32-gdb", "stopAtBeginningOfMainSubprogram", "pid", "" },
        .{ "C:/ext/debugAdapters/bin/OpenDebugAD7.exe", "stopAtEntry", "processId", "cppdbg" },
        .{ "vsdbg.exe", "stopAtEntry", "processId", "cppvsdbg" },
        .{ "another", "stopOnEntry", "pid", "" },
    };
    for (cases) |c| {
        const n = adapters.namesOf(c[0]);
        try testing.expectEqualStrings(c[1], n.stop_at_entry);
        try testing.expectEqualStrings(c[2], n.process);
        try testing.expectEqualStrings(c[3], n.id);
    }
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
        .extra = "{ \"MIMode\": \"gdb\", \"cwd\": \"C:/other\", \"setupCommands\": [{ \"text\": \"-x\" }] }",
    };
    const v = try adapters.launchArguments(a, adapters.namesOf("OpenDebugAD7"), l);
    try testing.expectEqualStrings(
        \\{"program":"a.exe","args":["x","y"],"cwd":"C:/other","stopAtEntry":true,"MIMode":"gdb","setupCommands":[{"text":"-x"}]}
    , try std.json.Stringify.valueAlloc(a, v, .{}));

    for ([_][]const u8{ "[1]", "MIMode: gdb", "{" }) |bad| {
        try testing.expectError(error.BadExtraArguments, adapters.launchArguments(a, adapters.default, .{ .program = "a", .cwd = "", .extra = bad }));
    }
    _ = try adapters.launchArguments(a, adapters.default, .{ .program = "a", .cwd = "", .extra = " " });
}

test "dap adapters: attach's arguments, the program given where its path is known" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const x = try adapters.attachArguments(a, adapters.namesOf("vsdbg"), .{ .process = 7, .program = "C:/w/a.exe" });
    try testing.expectEqualStrings("{\"processId\":7,\"program\":\"C:/w/a.exe\"}", try a.print("{f}", .{std.json.fmt(x, .{})}));
    const y = try adapters.attachArguments(a, adapters.namesOf("gdb"), .{ .process = 7, .program = "a.exe" });
    try testing.expectEqualStrings("{\"pid\":7}", try a.print("{f}", .{std.json.fmt(y, .{})}));
}
