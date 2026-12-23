//! Tests: an ACP agent's command as one line for each kind of shell, and
//! what is started for it (#553).

const std = @import("std");
const shell = @import("../shell.zig");
const Profiles = @import("../../../terminal/Profiles.zig");

const testing = std.testing;

fn with(a: std.mem.Allocator, command: []const u8) !shell.Shell {
    var p: Profiles = .init(testing.allocator);
    defer p.deinit();
    const found = [_]Profiles.Profile{.{ .name = "Default", .command = command }};
    p.found = &found;
    return shell.of(a, &p);
}

test "ide agents acp shell: a line for each shell, and how it is started" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const args = [_][]const u8{ "a b", "it's", "$x" };

    const cmd = try with(a, "C:\\Windows\\System32\\cmd.exe");
    // a whole line stays as it is
    try testing.expectEqualStrings("dir | findstr \"a b\" > out.txt", try shell.line(a, cmd, "dir | findstr \"a b\" > out.txt", &.{}));
    try testing.expectEqualStrings("echo \"a b\" it's $x \"a&b\"", try shell.line(a, cmd, "echo", &(args ++ .{"a&b"})));
    try testing.expectEqualStrings("\"C:\\Windows\\System32\\cmd.exe\" /s /c \"dir | findstr \"a b\"\"", (try shell.run(a, cmd, "dir | findstr \"a b\"")).command);

    const ps = try with(a, "\"C:\\Program Files\\PowerShell\\7\\pwsh.exe\" -NoLogo -NoExit");
    try testing.expectEqualStrings("echo 'a b' 'it''s' '$x'", try shell.line(a, ps, "echo", &args));
    try testing.expectEqualStrings("& 'C:\\Program Files\\x.exe' y", try shell.line(a, ps, "C:\\Program Files\\x.exe", &.{"y"}));
    try testing.expectEqualStrings("\"C:\\Program Files\\PowerShell\\7\\pwsh.exe\" \"-NoLogo\" -Command \"echo \\\"a\\\"\"", (try shell.run(a, ps, "echo \"a\"")).command);

    const bash = try with(a, "\"C:\\Program Files\\Git\\bin\\bash.exe\" --login -i");
    try testing.expectEqualStrings("echo 'a b' 'it'\\''s' '$x'", try shell.line(a, bash, "echo", &args));
    try testing.expectEqualStrings("'C:\\x\\y.exe' z", try shell.line(a, bash, "C:\\x\\y.exe", &.{"z"}));
    try testing.expectEqualStrings("\"C:\\Program Files\\Git\\bin\\bash.exe\" \"--login\" -c \"ls | wc -l\"", (try shell.run(a, bash, "ls | wc -l")).command);

    const msys = try with(a, "C:\\msys64\\msys2_shell.cmd -defterm -here -no-start -ucrt64");
    const r = try shell.run(a, msys, "ls *.zig && echo \"x\"");
    try testing.expectEqualStrings("\"C:\\msys64\\usr\\bin\\bash.exe\" -l -c \"ls *.zig && echo \\\"x\\\"\"", r.command);
    try testing.expectEqualStrings("UCRT64", r.env[0].value);
    try testing.expectEqual(2, r.env.len);

    const wsl = try with(a, "C:\\Windows\\System32\\wsl.exe -d Debian");
    try testing.expectEqualStrings("\"C:\\Windows\\System32\\wsl.exe\" \"-d\" \"Debian\" --exec bash -l -c \"ls\"", (try shell.run(a, wsl, "ls")).command);

    // a profile that is no shell known gives way to Command Prompt
    const other = try with(a, "C:\\bin\\python.exe");
    try testing.expectEqualStrings("Command Prompt", other.name);
    try testing.expectEqualStrings("\"cmd.exe\" /s /c \"ver\"", (try shell.run(a, other, "ver")).command);
}
