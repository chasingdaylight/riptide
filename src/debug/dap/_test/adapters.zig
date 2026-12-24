//! Tests: the arguments of `launch` in each known adapter's words, and a
//! target's extra ones put over them.

const std = @import("std");
const adapters = @import("../adapters.zig");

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
    const v = try adapters.launchArguments(a, adapters.namesOf("lldb-dap"), l);
    try testing.expectEqualStrings(
        \\{"program":"a.exe","args":["x","y"],"cwd":"C:/other","stopOnEntry":true,"runInTerminal":false,"initCommands":["settings list"]}
    , try std.json.Stringify.valueAlloc(a, v, .{}));

    for ([_][]const u8{ "[1]", "runInTerminal: false", "{" }) |bad| {
        try testing.expectError(error.BadExtraArguments, adapters.launchArguments(a, adapters.default, .{ .program = "a", .cwd = "", .extra = bad }));
    }
    _ = try adapters.launchArguments(a, adapters.default, .{ .program = "a", .cwd = "", .extra = " " });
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
