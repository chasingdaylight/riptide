//! Tests: what a language server is told of the project (#212).

const std = @import("std");
const server_setup = @import("../server_setup.zig");
const Project = @import("../../project/Project.zig");

const testing = std.testing;
const Io = std.Io;

test "ide server setup: ZLS is given the project's Zig, made absolute" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    var p: Project = try .open(testing.allocator, io, root);
    defer p.deinit();
    const abs = "C:/projects/x";

    // no Zig named: ZLS finds its own
    try testing.expect((try server_setup.of(a, .zig, &p, abs, abs)).options == null);
    try testing.expectEqualStrings("", try server_setup.key(a, .zig, &p, abs));

    p.settings.zig = try testing.allocator.dupe(u8, "tools/zig.exe");
    const s = try server_setup.of(a, .zig, &p, abs, abs);
    try testing.expectEqual(@as(usize, 0), s.arguments.len);
    const o = s.options orelse return error.TestUnexpectedResult;
    const exe = o.object.get("zig_exe_path") orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(try Io.Dir.path.resolveAlloc(a, &.{ abs, "tools/zig.exe" }), exe.string);
    try testing.expectEqualStrings("tools/zig.exe", try server_setup.key(a, .zig, &p, abs));
    // a bare name is left to ZLS, which looks for `zig` on PATH
    testing.allocator.free(p.settings.zig);
    p.settings.zig = try testing.allocator.dupe(u8, "zig");
    try testing.expect((try server_setup.of(a, .zig, &p, abs, abs)).options == null);
}

test "ide server setup: clangd is given the database's folder and its compilers" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    const abs = "C:/projects/x";

    {
        // without a database, nothing
        var p: Project = try .open(testing.allocator, io, root);
        defer p.deinit();
        try testing.expectEqual(@as(usize, 0), (try server_setup.of(a, .c, &p, abs, abs)).arguments.len);
        try testing.expectEqualStrings("", try server_setup.key(a, .c, &p, abs));
    }

    const database =
        \\[
        \\  {"directory": "C:/projects/x", "file": "a.c", "arguments": ["zig", "cc", "-c", "a.c"]},
        \\  {"directory": "C:/projects/x", "file": "b.c", "command": "zig cc -c b.c"},
        \\  {"directory": "C:/projects/x/sub", "file": "c.c", "arguments": ["..\\tools\\clang.exe", "-c", "c.c"]}
        \\]
    ;
    try tmp.dir.writeFile(io, .{ .sub_path = "compile_commands.json", .data = database });
    var p: Project = try .open(testing.allocator, io, root);
    defer p.deinit();
    const s = try server_setup.of(a, .c, &p, abs, abs);
    try testing.expect(s.options == null);
    try testing.expectEqual(@as(usize, 2), s.arguments.len);
    try testing.expectEqualStrings("--compile-commands-dir=C:/projects/x", s.arguments[0]);
    try testing.expectEqualStrings("--query-driver=**/zig,**/zig.exe,C:/projects/x/tools/clang.exe", s.arguments[1]);
    try testing.expectEqualStrings(abs, try server_setup.key(a, .c, &p, abs));

    // clang-tidy turned off, clangd is told and starts again
    p.settings.analysis.remove(.clang_tidy);
    const off = try server_setup.of(a, .c, &p, abs, abs);
    try testing.expectEqualStrings("--clang-tidy=0", off.arguments[0]);
    try testing.expectEqual(@as(usize, 3), off.arguments.len);
    try testing.expect(!std.mem.eql(u8, abs, try server_setup.key(a, .c, &p, abs)));
    p.settings.analysis.insert(.clang_tidy);

    // a database written since is read once the project is stale
    try tmp.dir.writeFile(io, .{ .sub_path = "compile_commands.json", .data = "[]" });
    try p.refreshCommands(io);
    try testing.expectEqual(@as(usize, 3), (p.compile_commands orelse return error.TestUnexpectedResult).entries.len);
    p.markStale();
    try p.refreshCommands(io);
    try testing.expectEqual(@as(usize, 0), (p.compile_commands orelse return error.TestUnexpectedResult).entries.len);
    try tmp.dir.writeFile(io, .{ .sub_path = "compile_commands.json", .data = database });
    p.markStale();
    try p.refreshCommands(io);

    // a database of its own names no Zig for clangd to ask
    const own = try server_setup.of(a, .c, &p, abs, "C:/local/clangd/1");
    try testing.expectEqualStrings("--compile-commands-dir=C:/local/clangd/1", own.arguments[0]);
    try testing.expectEqualStrings("--query-driver=C:/projects/x/tools/clang.exe", own.arguments[1]);
}
