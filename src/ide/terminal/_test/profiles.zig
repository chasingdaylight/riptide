//! Tests: the terminal's profiles, found and the user's, the default, the
//! lines kept, and the settings as the user's file keeps them.

const std = @import("std");
const Profiles = @import("../Profiles.zig");
const detect = @import("../detect.zig");

const testing = std.testing;

const found = [_]Profiles.Profile{
    .{ .name = "MSYS2 UCRT64", .command = "C:\\msys64\\msys2_shell.cmd -defterm -here -no-start -ucrt64" },
    .{ .name = "Command Prompt", .command = "C:\\Windows\\system32\\cmd.exe" },
};

test "ide terminal profiles: the default, a name, a command line of its own" {
    var p: Profiles = .init(testing.allocator);
    defer p.deinit();
    try testing.expectEqualStrings("cmd.exe", p.commandOf(""));
    p.found = &found;
    try testing.expectEqualStrings(found[0].command, p.commandOf(""));
    try testing.expectEqualStrings("MSYS2 UCRT64", p.nameOf("") orelse "");
    try testing.expectEqualStrings(found[1].command, p.commandOf("Command Prompt"));
    try testing.expectEqualStrings("ping 127.0.0.1", p.commandOf("ping 127.0.0.1"));
    try testing.expect(p.nameOf("ping 127.0.0.1") == null);
    // a default the user names; one that is gone leaves the first found
    try p.setDefault("Command Prompt");
    try testing.expectEqualStrings(found[1].command, p.commandOf(""));
    try p.setDefault("Gone");
    try testing.expectEqualStrings(found[0].command, p.commandOf(""));
    // the user's own, and one in the place of a found one
    try p.addProfile("Zsh", "zsh.exe -l");
    try p.addProfile("Command Prompt", "cmd.exe /k echo hi");
    try testing.expectEqualStrings("cmd.exe /k echo hi", p.commandOf("Command Prompt"));
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const all = try p.all(arena_state.allocator());
    try testing.expectEqual(@as(usize, 3), all.len);
    try testing.expectEqualStrings("MSYS2 UCRT64", all[0].name);
    try testing.expectEqualStrings("Zsh", all[1].name);
    try testing.expectEqualStrings("cmd.exe /k echo hi", all[2].command);
    p.removeProfile(0);
    try testing.expectEqual(@as(usize, 1), p.own.items.len);
}

test "ide terminal profiles: the lines kept, and the settings written and read back" {
    var p: Profiles = .init(testing.allocator);
    defer p.deinit();
    try testing.expectEqual(@as(usize, Profiles.default_scrollback), p.lines());
    p.setScrollback("5000");
    try testing.expectEqual(@as(usize, 5000), p.lines());
    p.setScrollback("lots");
    try testing.expectEqual(@as(usize, 5000), p.lines());
    p.setScrollback("1000000");
    try testing.expectEqual(@as(usize, Profiles.max_scrollback), p.lines());
    p.setScrollback("");
    try testing.expectEqual(@as(usize, Profiles.default_scrollback), p.lines());
    const empty = try p.write(testing.allocator);
    defer testing.allocator.free(empty);
    try testing.expectEqualStrings("", empty);

    p.setScrollback("300");
    try p.setDefault("Git Bash");
    try p.addProfile("Bash \"here\"", "\"C:\\Program Files\\Git\\bin\\bash.exe\" --login -i");
    const text = try p.write(testing.allocator);
    defer testing.allocator.free(text);
    var q: Profiles = .init(testing.allocator);
    defer q.deinit();
    try q.read(text);
    try testing.expectEqual(@as(usize, 300), q.lines());
    try testing.expectEqualStrings("Git Bash", q.default_name);
    try testing.expectEqual(@as(usize, 1), q.own.items.len);
    try testing.expectEqualStrings("Bash \"here\"", q.own.items[0].name);
    try testing.expectEqualStrings(p.own.items[0].command, q.own.items[0].command);
}

const Disk = struct {
    files: []const []const u8,

    fn has(ctx: ?*anyopaque, file: []const u8) bool {
        const self: *const Disk = @ptrCast(@alignCast(ctx orelse return false));
        for (self.files) |f| if (std.ascii.eqlIgnoreCase(f, file)) return true;
        return false;
    }
};

test "ide terminal profiles: those found, MSYS2 first, Git Bash from PATH" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var env: std.process.Environ.Map = .init(testing.allocator);
    defer env.deinit();
    try env.put("SystemRoot", "C:\\Windows");
    try env.put("SystemDrive", "D:");
    try env.put("ComSpec", "C:\\Windows\\system32\\cmd.exe");
    try env.put("ProgramFiles", "C:\\Program Files");
    try env.put("PATH", "C:\\Windows;E:\\Tools\\Git\\cmd\\;C:\\Other");

    // nothing but cmd
    var none: Disk = .{ .files = &.{} };
    const bare = try detect.profiles(arena, &env, .{ .ctx = &none, .func = Disk.has });
    try testing.expectEqual(@as(usize, 1), bare.len);
    try testing.expectEqualStrings("Command Prompt", bare[0].name);
    try testing.expectEqualStrings("C:\\Windows\\system32\\cmd.exe", bare[0].command);

    var all: Disk = .{ .files = &.{
        "D:\\msys64\\msys2_shell.cmd",
        "C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe",
        "C:\\Program Files\\PowerShell\\7\\pwsh.exe",
        "E:\\Tools\\Git\\cmd\\git.exe",
        "E:\\Tools\\Git\\bin\\bash.exe",
        "C:\\Windows\\System32\\wsl.exe",
    } };
    const ps = try detect.profiles(arena, &env, .{ .ctx = &all, .func = Disk.has });
    const names = [_][]const u8{ "MSYS2 UCRT64", "Command Prompt", "Windows PowerShell", "PowerShell", "Git Bash", "WSL" };
    try testing.expectEqual(names.len, ps.len);
    for (names, ps) |n, p| try testing.expectEqualStrings(n, p.name);
    try testing.expectEqualStrings("D:\\msys64\\msys2_shell.cmd -defterm -here -no-start -ucrt64", ps[0].command);
    try testing.expectEqualStrings("\"C:\\Program Files\\PowerShell\\7\\pwsh.exe\"", ps[3].command);
    // PowerShell 7 alone is told to send no telemetry
    for (ps, 0..) |p, i| try testing.expectEqual(@as(usize, if (i == 3) 1 else 0), p.env.len);
    try testing.expectEqualStrings("POWERSHELL_TELEMETRY_OPTOUT", ps[3].env[0].name);
    try testing.expectEqualStrings("1", ps[3].env[0].value);
    try testing.expectEqualStrings("E:\\Tools\\Git\\bin\\bash.exe --login -i", ps[4].command);
}

test "ide terminal profiles: PowerShell 7 on PATH, in the usual folders, by the Store's alias" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var env: std.process.Environ.Map = .init(testing.allocator);
    defer env.deinit();
    try env.put("ProgramFiles", "C:\\Program Files");
    try env.put("ProgramFiles(x86)", "C:\\Program Files (x86)");
    try env.put("LOCALAPPDATA", "C:\\Users\\me\\AppData\\Local");
    try env.put("USERPROFILE", "C:\\Users\\me");
    try env.put("PATH", "C:\\Windows;D:\\Tools\\ps7\\");
    // in the order they are looked for, each found where those before it are not there
    const places = [_]struct { []const u8, []const u8 }{
        .{ "D:\\Tools\\ps7\\pwsh.exe", "D:\\Tools\\ps7\\pwsh.exe" },
        .{ "C:\\Program Files\\PowerShell\\7\\pwsh.exe", "\"C:\\Program Files\\PowerShell\\7\\pwsh.exe\"" },
        .{ "C:\\Program Files (x86)\\PowerShell\\7\\pwsh.exe", "\"C:\\Program Files (x86)\\PowerShell\\7\\pwsh.exe\"" },
        .{ "C:\\Users\\me\\AppData\\Local\\Microsoft\\powershell\\pwsh.exe", "C:\\Users\\me\\AppData\\Local\\Microsoft\\powershell\\pwsh.exe" },
        .{ "C:\\Users\\me\\AppData\\Local\\Microsoft\\WindowsApps\\pwsh.exe", "C:\\Users\\me\\AppData\\Local\\Microsoft\\WindowsApps\\pwsh.exe" },
        .{ "C:\\Users\\me\\.dotnet\\tools\\pwsh.exe", "C:\\Users\\me\\.dotnet\\tools\\pwsh.exe" },
        .{ "C:\\Users\\me\\scoop\\shims\\pwsh.exe", "C:\\Users\\me\\scoop\\shims\\pwsh.exe" },
    };
    var files: [places.len][]const u8 = undefined;
    for (places, &files) |p, *f| f.* = p[0];
    for (places, 0..) |p, i| {
        var disk: Disk = .{ .files = files[i..] };
        const ps = try detect.profiles(arena, &env, .{ .ctx = &disk, .func = Disk.has });
        try testing.expectEqual(2, ps.len);
        try testing.expectEqualStrings("PowerShell", ps[1].name);
        try testing.expectEqualStrings(p[1], ps[1].command);
    }
    var none: Disk = .{ .files = &.{} };
    try testing.expectEqual(1, (try detect.profiles(arena, &env, .{ .ctx = &none, .func = Disk.has })).len);
}

test "ide terminal profiles: a package's, unless one found or the user's has its name" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var p: Profiles = .init(testing.allocator);
    defer p.deinit();
    p.found = &found;
    p.packaged = &.{ .{ .name = "PowerShell", .command = "packaged.exe" }, .{ .name = "Command Prompt", .command = "other.exe" } };
    try testing.expectEqualStrings("packaged.exe", p.commandOf("PowerShell"));
    try testing.expectEqualStrings(found[1].command, p.commandOf("Command Prompt"));
    try testing.expectEqual(3, (try p.all(arena)).len);
    // never the default by itself
    try testing.expectEqualStrings("MSYS2 UCRT64", p.default().name);
    try p.setDefault("PowerShell");
    try testing.expectEqualStrings("packaged.exe", p.commandOf(""));
    p.found = &.{ found[0], found[1], .{ .name = "PowerShell", .command = "found.exe" } };
    try testing.expectEqualStrings("found.exe", p.commandOf("PowerShell"));
    try testing.expectEqual(3, (try p.all(arena)).len);
    try p.addProfile("PowerShell", "mine.exe");
    try testing.expectEqualStrings("mine.exe", p.commandOf("PowerShell"));
    const all = try p.all(arena);
    try testing.expectEqual(3, all.len);
    try testing.expectEqualStrings("mine.exe", all[2].command);
}

test "ide terminal profiles: the agents found on PATH, and an agent's profile written and read back" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var env: std.process.Environ.Map = .init(testing.allocator);
    defer env.deinit();
    try env.put("SystemRoot", "C:\\Windows");
    try env.put("PATH", "C:\\Windows;C:\\Users\\me\\.local\\bin\\;D:\\Tools");
    var none: Disk = .{ .files = &.{} };
    const bare = try detect.profiles(arena, &env, .{ .ctx = &none, .func = Disk.has });
    for (bare) |p| try testing.expect(p.agent == null);
    var some: Disk = .{ .files = &.{ "C:\\Users\\me\\.local\\bin\\claude.exe", "D:\\Tools\\opencode.exe", "C:\\Windows\\opencode.exe" } };
    const ps = try detect.profiles(arena, &env, .{ .ctx = &some, .func = Disk.has });
    const agents = ps[ps.len - 2 ..];
    try testing.expectEqualStrings("Claude Code", agents[0].name);
    try testing.expectEqualStrings("C:\\Users\\me\\.local\\bin\\claude.exe", agents[0].command);
    try testing.expectEqual(@as(?Profiles.Agent, .claude), agents[0].agent);
    // the first on PATH
    try testing.expectEqualStrings("C:\\Windows\\opencode.exe", agents[1].command);
    try testing.expectEqual(@as(?Profiles.Agent, .opencode), agents[1].agent);

    var p: Profiles = .init(testing.allocator);
    defer p.deinit();
    p.found = ps;
    try testing.expect(p.hasAgent());
    try testing.expectEqual(@as(usize, 2), (try p.agents(arena)).len);
    // the default stays a shell
    try testing.expect(p.default().agent == null);
    try testing.expectEqual(@as(?Profiles.Agent, .claude), p.agentOf("Claude Code"));
    // a user's profile without the field takes a found agent's place as a shell
    try p.addProfile("Claude Code", "claude --verbose");
    try testing.expect(p.agentOf("Claude Code") == null);
    try p.read("terminal_profile: {name: \"Mine\", command: \"claude.cmd\", agent: \"claude\"}");
    try testing.expectEqual(@as(?Profiles.Agent, .claude), p.agentOf("Mine"));
    try p.setProfile(1, "Mine", "claude.cmd --x");
    try testing.expectEqual(@as(?Profiles.Agent, .claude), p.agentOf("Mine"));
    const text = try p.write(testing.allocator);
    defer testing.allocator.free(text);
    try testing.expect(std.mem.find(u8, text, "agent: claude") != null or std.mem.find(u8, text, "agent: \"claude\"") != null);
    var q: Profiles = .init(testing.allocator);
    defer q.deinit();
    try q.read(text);
    try testing.expectEqual(@as(?Profiles.Agent, .claude), q.agentOf("Mine"));
    try testing.expect(q.agentOf("Claude Code") == null);
}

test "terminal profiles: the console host, rstd's own unless the user says another" {
    var p: Profiles = .init(testing.allocator);
    defer p.deinit();
    try testing.expectEqual(.server, p.hostWanted());
    try p.read("terminal_host: conhost\n");
    try testing.expectEqual(.server, p.hostWanted());
    try p.read("terminal_host: system\n");
    try testing.expectEqual(.system, p.hostWanted());
    // Windows' own takes its place where its files are missing
    try p.read("terminal_host: packaged\n");
    try testing.expectEqual(null, p.hostWanted());
    const text = try p.write(testing.allocator);
    defer testing.allocator.free(text);
    var q: Profiles = .init(testing.allocator);
    defer q.deinit();
    try q.read(text);
    try testing.expectEqual(.packaged, q.host);
    q.setHost("server");
    const none = try q.write(testing.allocator);
    defer testing.allocator.free(none);
    try testing.expectEqualStrings("", none);
}
