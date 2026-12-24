//! Tests: the server for C of a project whose commands are `zig cc`'s
//! (#470), the fake one, is given a database written with Clang's commands
//! and the headers the Zig running the tests names, written again as the
//! project's changes.
//! cspell:ignore nostdlibinc

const std = @import("std");
const build_options = @import("build_options");
const frame_test = @import("frame.zig");
const CompileCommands = @import("../../project/CompileCommands.zig");
const Settings = @import("../../project/Settings.zig");

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;

fn waitServer(f: *Fixture) ![]const u8 {
    for (0..3000) |_| {
        try f.step();
        if (f.frame.servers.get(.c)) |s| if (std.mem.find(u8, s.log.items, "arguments: ")) |at| {
            const rest = s.log.items[at + "arguments: ".len ..];
            if (std.mem.findScalar(u8, rest, '\n')) |end| return rest[0..end];
        };
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

fn entry(arena: std.mem.Allocator, target: []const u8) ![]const u8 {
    return arena.print("[{{\"directory\": \".\", \"file\": \"a.c\", \"arguments\": [\"zig\", \"cc\", \"-target\", \"{s}\", \"-DX\", \"-c\", \"a.c\"]}}]", .{target});
}

/// The arguments of the one entry of the database in `dir`, joined.
fn written(arena: std.mem.Allocator, dir: []const u8) ![]const u8 {
    var db = (try CompileCommands.load(testing.allocator, testing.io, dir)) orelse return error.NoDatabase;
    defer db.deinit();
    try testing.expectEqual(@as(usize, 1), db.entries.len);
    return CompileCommands.join(arena, db.entries[0].args);
}

test "ide clangd database: zig cc's commands as Clang's, with Zig's headers" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cwd = try std.process.currentPathAlloc(io, a);
    var settings: Settings = .init(testing.allocator);
    defer settings.deinit();
    settings.c_server = try testing.allocator.dupe(u8, try Io.Dir.path.resolveAlloc(a, &.{ cwd, build_options.fake_lsp_exe }));
    settings.zig = try testing.allocator.dupe(u8, try Io.Dir.path.resolveAlloc(a, &.{ cwd, build_options.zig_exe }));
    const text = try settings.write(testing.allocator);
    defer testing.allocator.free(text);
    try tmp.dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = text });
    try tmp.dir.writeFile(io, .{ .sub_path = "compile_commands.json", .data = try entry(a, "x86_64-linux-musl") });
    try tmp.dir.writeFile(io, .{ .sub_path = "a.c", .data = "int a;\n" });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    const local = try Io.Dir.path.resolveAlloc(a, &.{ cwd, root, "local" });
    f.frame.packages.local = local;
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    try f.frame.openFile(try a.print("{s}/a.c", .{root}));

    const flag = "--compile-commands-dir=";
    const arguments = try waitServer(&f);
    try testing.expect(std.mem.startsWith(u8, arguments, flag));
    // no compiler is left for clangd to ask
    try testing.expect(std.mem.find(u8, arguments, "--query-driver") == null);
    const dir = try a.dupe(u8, arguments[flag.len..]);
    try testing.expect(std.mem.startsWith(u8, dir, local));
    const got = try written(a, dir);
    try testing.expect(std.mem.startsWith(u8, got, "clang --target=x86_64-unknown-linux"));
    try testing.expect(std.mem.find(u8, got, "-musl -nostdlibinc -idirafter ") != null);
    try testing.expect(std.mem.endsWith(u8, got, " -DX -c a.c"));

    // the project's changed, clangd's is written again, and it runs on
    const start = f.frame.servers.startOf(.c);
    try tmp.dir.writeFile(io, .{ .sub_path = "compile_commands.json", .data = try entry(a, "aarch64-linux-musl") });
    f.frame.projects.markStale();
    for (0..3000) |_| {
        try f.step();
        if (std.mem.startsWith(u8, try written(a, dir), "clang --target=aarch64-unknown-linux")) break;
        try io.sleep(.fromMilliseconds(10), .awake);
    } else return error.TestTimedOut;
    try testing.expectEqual(start, f.frame.servers.startOf(.c));
}
