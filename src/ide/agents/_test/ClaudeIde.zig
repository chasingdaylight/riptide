//! Tests: Claude Code's `ide` server on an endpoint of the test's own:
//! started with a Claude Code tab, which is given its port; its lock file
//! in a folder of the test's (never the user's); the handshake as the CLI
//! makes it; the selection sent as it changes; Send Reference to Agent as
//! an at-mention; the lock file deleted at the end, and a dead RIPTIDE's
//! deleted as it is first written (#514).

const std = @import("std");
const frame_test = @import("../../_test/frame.zig");
const Fake = @import("fake_endpoint.zig");
const ClaudeIde = @import("../ClaudeIde.zig");
const launch = @import("../launch.zig");
const Profiles = @import("../../terminal/Profiles.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

/// No process runs.
fn noneRuns(_: u32) bool {
    return false;
}

fn count(fake: *const Fake, needle: []const u8) usize {
    var n: usize = 0;
    for (fake.sent.items) |s| n += @intFromBool(std.mem.find(u8, s.body, needle) != null);
    return n;
}

test "ide agents claude ide: the port in a Claude tab, the lock file, the handshake, the selection, a mention" {
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const config = try std.Io.Dir.cwd().realPathFileAlloc(io, try arena.print(".zig-cache/tmp/{s}", .{tmp.sub_path}), arena);

    var fake: Fake = .{ .gpa = testing.allocator, .port = 23456 };
    defer fake.deinit();
    var f: Fixture = undefined;
    try f.init();
    var live = true;
    defer if (live) f.deinit();
    f.frame.io = io;
    f.frame.claude_ide.core.starter = .{ .ctx = &fake, .start = Fake.start };
    f.frame.claude_ide.core.pid = 42;
    f.frame.claude_ide.config_dir = config;
    f.frame.claude_ide.running = noneRuns;
    try tmp.dir.createDirPath(io, "ide");
    try tmp.dir.writeFile(io, .{ .sub_path = "ide/11111.lock", .data = "{\"pid\":7,\"ideName\":\"RIPTIDE\"}" });
    const found = [_]Profiles.Profile{
        .{ .name = "Fake Claude", .command = "claude", .agent = .claude },
        .{ .name = "Fake opencode", .command = "opencode", .agent = .opencode },
    };
    f.frame.terminals.profiles.found = &found;

    // opencode's tab does not start it
    _ = try launch.start(&f.frame, arena, "Fake opencode");
    try testing.expectEqual(@as(usize, 0), fake.starts);
    const claude = try launch.start(&f.frame, arena, "Fake Claude");
    try testing.expectEqual(@as(usize, 1), fake.starts);
    try testing.expectEqual(@as(usize, 2), claude.env.len);
    try testing.expectEqualStrings(ClaudeIde.port_var, claude.env[0].name);
    try testing.expectEqualStrings("23456", claude.env[0].value);
    try testing.expectEqualStrings("true", claude.env[1].value);

    const lock = try tmp.dir.readFileAlloc(io, "ide/23456.lock", arena, .limited(1 << 12));
    try testing.expectError(error.FileNotFound, tmp.dir.access(io, "ide/11111.lock", .{}));
    const parsed = try std.json.parseFromSliceLeaky(struct {
        pid: u32,
        workspaceFolders: []const []const u8,
        ideName: []const u8,
        transport: []const u8,
        authToken: []const u8,
    }, arena, lock, .{});
    try testing.expectEqual(@as(u32, 42), parsed.pid);
    try testing.expectEqualStrings("RIPTIDE", parsed.ideName);
    try testing.expectEqualStrings("ws", parsed.transport);
    try testing.expectEqualStrings(fake.token, parsed.authToken);
    try testing.expectEqual(@as(usize, 0), parsed.workspaceFolders.len);

    // the CLI's handshake, as claudecode.nvim records it
    try fake.message(1,
        \\{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{"roots":{}},"clientInfo":{"name":"claude-code","version":"2.1.312"}}}
    );
    try fake.message(1,
        \\{"jsonrpc":"2.0","method":"notifications/initialized"}
    );
    try fake.message(1,
        \\{"jsonrpc":"2.0","method":"ide_connected","params":{"pid":4242}}
    );
    try fake.message(1,
        \\{"jsonrpc":"2.0","id":1,"method":"tools/list"}
    );
    try f.step();
    try testing.expect(std.mem.find(u8, fake.sent.items[0].body, "\"protocolVersion\":\"2025-03-26\"") != null);
    try testing.expect(std.mem.find(u8, fake.sent.items[0].body, "\"name\":\"riptide-ide\"") != null);
    try testing.expect(std.mem.find(u8, fake.sent.items[1].body, "\"name\":\"openDiff\"") != null);
    try testing.expect(std.mem.find(u8, fake.sent.items[1].body, "\"name\":\"executeCode\"") == null);

    // a text tab's selection, sent once, then again as it changes
    _ = try f.frame.documents.adopt("C:\\p\\s.zig", try testing.allocator.dupe(u8, "const a = 1;\nconst b = 2;\n"));
    try f.frame.openFile("C:\\p\\s.zig");
    for (0..3) |_| try f.step();
    try testing.expectEqual(@as(usize, 1), count(&fake, "\"method\":\"selection_changed\""));
    const doc = f.frame.documents.find("C:\\p\\s.zig") orelse return error.TestUnexpectedResult;
    try doc.buf.setSelections(&.{.{ .cursor = 18, .mark = 13 }}, 0);
    for (0..2) |_| try f.step();
    try testing.expectEqual(@as(usize, 2), count(&fake, "\"method\":\"selection_changed\""));
    try testing.expect(std.mem.find(u8, try fake.lastSent(), "\"text\":\"const\"") != null);
    try testing.expect(f.frame.claude_ide.latest != null);

    // a mention for a connected Claude Code, 0-based lines
    try testing.expect(try f.frame.claude_ide.mention(arena, "C:\\p\\s.zig", .{ 2, 2 }));
    try testing.expect(std.mem.find(u8, try fake.lastSent(), "\"method\":\"at_mentioned\",\"params\":{\"filePath\":\"C:\\\\p\\\\s.zig\",\"lineStart\":1,\"lineEnd\":1}") != null);

    // gone: no client, no mention; the lock file deleted with the window
    try fake.events.append(testing.allocator, .{ .closed = 1 });
    try f.step();
    try testing.expect(!try f.frame.claude_ide.mention(arena, "C:\\p\\s.zig", null));
    live = false;
    f.deinit();
    try testing.expectError(error.FileNotFound, tmp.dir.access(io, "ide/23456.lock", .{}));
}

test "ide agents claude ide: Claude's folder from CLAUDE_CONFIG_DIR, else the profile's .claude" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var env: std.process.Environ.Map = .init(testing.allocator);
    defer env.deinit();
    try testing.expect(try ClaudeIde.folderOf(arena, &env) == null);
    try env.put("USERPROFILE", "C:\\Users\\u");
    try testing.expectEqualStrings("C:\\Users\\u\\.claude", (try ClaudeIde.folderOf(arena, &env)) orelse "");
    try env.put("CLAUDE_CONFIG_DIR", "D:\\c");
    try testing.expectEqualStrings("D:\\c", (try ClaudeIde.folderOf(arena, &env)) orelse "");
}
