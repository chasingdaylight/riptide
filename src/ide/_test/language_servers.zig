//! Tests: the project's language server, the fake one `zig build test`
//! builds, started for a Zig file the project has open; its diagnostics as
//! problems and notes as the file changes, and gone when the setting is.

const std = @import("std");
const build_options = @import("build_options");
const frame_test = @import("frame.zig");
const problems = @import("../problems.zig");
const Settings = @import("../../project/Settings.zig");

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;
const Problem = problems.Problem;

/// Steps until the problems are `n` in number, for five seconds at most.
fn waitProblems(f: *Fixture, n: usize) ![]const Problem {
    for (0..500) |_| {
        try f.step();
        const all = try problems.list(&f.frame);
        if (all.len == n) return all;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

/// Writes the project's settings, naming `server` as the Zig server.
fn writeSettings(io: Io, dir: Io.Dir, server: []const u8) !void {
    var settings: Settings = .init(testing.allocator);
    defer settings.deinit();
    settings.zig_server = try testing.allocator.dupe(u8, server);
    const text = try settings.write(testing.allocator);
    defer testing.allocator.free(text);
    try dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = text });
}

test "ide language servers: a file's diagnostics as problems and notes, as it changes" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // the server's path as the tests have it is from the working folder
    const cwd = try std.process.currentPathAlloc(io, a);
    try writeSettings(io, tmp.dir, try Io.Dir.path.resolveAlloc(a, &.{ cwd, build_options.fake_lsp_exe }));
    try tmp.dir.writeFile(io, .{ .sub_path = "a.zig", .data = "const a = 1;\nbad\n" });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    // no server until a Zig file is open
    try testing.expect(f.frame.servers.get(.zig) == null);
    const path = try a.print("{s}/a.zig", .{root});
    try f.frame.openFile(path);

    const found = try waitProblems(&f, 1);
    try testing.expectEqualStrings("bad on line 2", found[0].message);
    try testing.expectEqual(problems.Severity.@"error", found[0].severity);
    try testing.expectEqual(@as(u32, 2), found[0].line);
    try testing.expectEqual(@as(u32, 1), found[0].column);
    const notes = try problems.notesOf(&f.frame, a, path);
    try testing.expectEqual(@as(usize, 1), notes.len);
    try testing.expectEqual(@as(u64, 1), notes[0].line);

    // an edit not saved is what the server sees
    const doc = f.frame.documents.find(path) orelse return error.TestUnexpectedResult;
    try doc.buf.replace(.{ .min = 0, .max = doc.buf.len() }, "const a = 1;\n\n// odd\n");
    for (0..500) |_| {
        try f.step();
        const now = try problems.list(&f.frame);
        if (now.len == 1 and now[0].severity == .warning) break;
        try io.sleep(.fromMilliseconds(10), .awake);
    } else return error.TestTimedOut;
    try testing.expectEqual(@as(u32, 3), (try problems.list(&f.frame))[0].line);

    // the setting emptied, the server stops and its problems go
    try writeSettings(io, tmp.dir, "");
    const p = if (f.frame.projects.current) |*p| p else return error.TestUnexpectedResult;
    try p.reloadSettings(io);
    _ = try waitProblems(&f, 0);
    try testing.expect(f.frame.servers.get(.zig) == null);
}

test "ide language servers: a server that cannot be started is told once" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try writeSettings(io, tmp.dir, "riptide-no-such-server");
    try tmp.dir.writeFile(io, .{ .sub_path = "a.zig", .data = "bad\n" });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    try f.frame.openFile(try a.print("{s}/a.zig", .{root}));
    for (0..500) |_| {
        try f.step();
        if (std.mem.startsWith(u8, f.frame.status, "Language server ")) break;
        try io.sleep(.fromMilliseconds(10), .awake);
    } else return error.TestTimedOut;
    try testing.expectEqualStrings("Language server riptide-no-such-server could not be started", f.frame.status);
    // not started again
    const server = f.frame.servers.get(.zig) orelse return error.TestUnexpectedResult;
    for (0..5) |_| try f.step();
    try testing.expectEqual(server, f.frame.servers.get(.zig) orelse return error.TestUnexpectedResult);
}

/// Steps until the log of the server of `lang` holds `text`, for five
/// seconds at most.
fn waitLog(f: *Fixture, lang: Settings.Language, text: []const u8) !void {
    for (0..500) |_| {
        try f.step();
        if (f.frame.servers.get(lang)) |s| if (std.mem.find(u8, s.log.items, text) != null) return;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

test "ide language servers: told the project's Zig and compilation database, and started again when its Zig changes" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cwd = try std.process.currentPathAlloc(io, a);
    const fake = try Io.Dir.path.resolveAlloc(a, &.{ cwd, build_options.fake_lsp_exe });
    var settings: Settings = .init(testing.allocator);
    defer settings.deinit();
    settings.zig_server = try testing.allocator.dupe(u8, fake);
    settings.c_server = try testing.allocator.dupe(u8, fake);
    settings.zig = try testing.allocator.dupe(u8, "tools/zig.exe");
    const text = try settings.write(testing.allocator);
    defer testing.allocator.free(text);
    try tmp.dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = text });
    try tmp.dir.writeFile(io, .{ .sub_path = "compile_commands.json", .data = "[{\"directory\": \".\", \"file\": \"a.c\", \"arguments\": [\"clang\", \"-c\", \"a.c\"]}]" });
    try tmp.dir.writeFile(io, .{ .sub_path = "a.zig", .data = "const a = 1;\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "a.c", .data = "int a;\n" });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    // a text tab shows one file at a time
    const zig_file = try a.print("{s}/a.zig", .{root});
    try f.frame.openFile(zig_file);
    const abs = try Io.Dir.path.resolveAlloc(a, &.{ cwd, root });
    const zig_exe = try Io.Dir.path.resolveAlloc(a, &.{ abs, "tools/zig.exe" });
    const options = try std.json.Stringify.valueAlloc(a, .{ .zig_exe_path = zig_exe }, .{});
    try waitLog(&f, .zig, try a.print("options: {s}", .{options}));
    try waitLog(&f, .zig, "arguments: \n");
    try f.frame.openFile(try a.print("{s}/a.c", .{root}));
    try waitLog(&f, .c, try a.print("arguments: --compile-commands-dir={s} --query-driver=**/clang,**/clang.exe\n", .{abs}));
    try waitLog(&f, .c, "options: null");

    // another Zig: the Zig server starts again, the C server runs on
    const zig_start = f.frame.servers.startOf(.zig);
    const c_start = f.frame.servers.startOf(.c);
    const p = if (f.frame.projects.current) |*p| p else return error.TestUnexpectedResult;
    testing.allocator.free(settings.zig);
    settings.zig = try testing.allocator.dupe(u8, "zig");
    const again = try settings.write(testing.allocator);
    defer testing.allocator.free(again);
    try tmp.dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = again });
    try p.reloadSettings(io);
    try f.frame.openFile(zig_file);
    try waitLog(&f, .zig, "options: null");
    try testing.expect(f.frame.servers.startOf(.zig) > zig_start);
    try testing.expectEqual(c_start, f.frame.servers.startOf(.c));
}
