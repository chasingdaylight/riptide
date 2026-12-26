const std = @import("std");
const Manifest = @import("../Manifest.zig");
const rules = @import("../rules.zig");

const testing = std.testing;

fn readOk(arena: std.mem.Allocator, text: []const u8) !Manifest {
    return switch (try Manifest.read(arena, text)) {
        .ok => |m| m,
        .bad => |p| {
            std.debug.print("line {d}: {s}\n", .{ p.line, p.message });
            return error.TestUnexpectedResult;
        },
    };
}

/// Why `text` is not read.
fn readBad(arena: std.mem.Allocator, text: []const u8) ![]const u8 {
    return switch (try Manifest.read(arena, text)) {
        .ok => error.TestUnexpectedResult,
        .bad => |p| p.message,
    };
}

test "a language server's manifest" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const m = try readOk(arena_state.allocator(), @embedFile("manifests/zls.riptide_package"));
    try testing.expectEqualStrings("zls", m.name);
    try testing.expectEqualStrings("0.17.1", m.version_text);
    try testing.expectEqual(std.SemanticVersion{ .major = 0, .minor = 17, .patch = 1 }, m.version);
    try testing.expectEqualStrings("ZLS", m.title);
    try testing.expectEqualStrings("MIT", m.license);
    try testing.expectEqual(std.SemanticVersion{ .major = 0, .minor = 1, .patch = 0 }, m.riptide);
    try testing.expectEqual(2, m.downloads.len);
    const d = m.download("x86_64-windows") orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("https://github.com/zigtools/zls/releases/download/0.17.1/zls-x86_64-windows.zip", d.url);
    try testing.expectEqual(0x49, d.sha256[0]);
    try testing.expectEqual(0x3f, d.sha256[31]);
    try testing.expectEqual(4884740, d.size);
    try testing.expectEqual(.zip, d.format);
    try testing.expect(m.download("x86_64-linux") == null);
    const ls = m.language_server orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("zig", ls.language);
    try testing.expectEqual(2, ls.file_endings.len);
    try testing.expectEqualStrings("zon", ls.file_endings[1]);
    try testing.expectEqualStrings("zls.exe", ls.command);
    try testing.expectEqual(0, ls.arguments.len);
    try testing.expect(m.theme == null);
    try testing.expectEqualStrings("language server", m.kindName());
}

test "a theme's manifest, bare values and a field not known" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const m = try readOk(arena_state.allocator(), @embedFile("manifests/theme.riptide_package"));
    try testing.expectEqualStrings("dusk", m.name);
    try testing.expectEqualStrings("1.0.0", m.version_text);
    const t = m.theme orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("dusk.riptide_theme", t.file);
    const d = m.download("x86_64-windows") orelse return error.TestUnexpectedResult;
    try testing.expectEqual(.file, d.format);
    try testing.expectEqual(0xff, d.sha256[31]);
    try testing.expectEqualStrings("", m.homepage);
}

test "a font's manifest, its one download for any machine" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const m = try readOk(arena_state.allocator(), @embedFile("manifests/font.riptide_package"));
    const f = m.font orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("NotoSansJP-Regular.otf", f.file);
    try testing.expectEqualStrings("font", m.kindName());
    for ([_][]const u8{ "x86_64-windows", "aarch64-macos" }) |p| try testing.expect(m.download(p) != null);
}

test "a terminal profile's manifest" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const text = @embedFile("manifests/shell.riptide_package");
    const m = try readOk(a, text);
    const t = m.terminal_profile orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("PowerShell", t.name);
    try testing.expectEqualStrings("pwsh.exe", t.command);
    try testing.expectEqual(1, t.arguments.len);
    try testing.expectEqualStrings("-NoLogo", t.arguments[0]);
    try testing.expectEqual(1, t.environment.len);
    try testing.expectEqualStrings("POWERSHELL_TELEMETRY_OPTOUT", t.environment[0].name);
    try testing.expectEqualStrings("1", t.environment[0].value);
    for ([_][2][]const u8{ .{ "OPT OUT\": \"1\"", "is not a variable's name" }, .{ "OPT_OUT\"", "OPT_OUT has no value" } }) |bad| {
        const other = try std.mem.replaceOwned(u8, a, text, "POWERSHELL_TELEMETRY_OPTOUT: \"1\"", try a.print("\"{s}", .{bad[0]}));
        try testing.expect(std.mem.find(u8, try readBad(a, other), bad[1]) != null);
    }
    try testing.expectEqualStrings("terminal profile", m.kindName());
    const outside = try std.mem.replaceOwned(u8, a, text, "command: \"pwsh.exe\"", "command: \"../pwsh.exe\"");
    try testing.expect(std.mem.find(u8, try readBad(a, outside), "not a path inside") != null);
    const nameless = try std.mem.replaceOwned(u8, a, text, "name: \"PowerShell\"", "");
    try testing.expectEqualStrings("terminal_profile has no name", try readBad(a, nameless));
}

test "a clang-tidy's manifest" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const text = @embedFile("manifests/tidy.riptide_package");
    const m = try readOk(a, text);
    const t = m.clang_tidy orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("bin/clang-tidy.exe", t.command);
    try testing.expectEqualStrings("static analysis", m.kindName());
    const outside = try std.mem.replaceOwned(u8, a, text, "\"bin/", "\"../");
    try testing.expect(std.mem.find(u8, try readBad(a, outside), "not a path inside") != null);
    const none = try std.mem.replaceOwned(u8, a, text, "command:", "program:");
    try testing.expectEqualStrings("clang_tidy has no command", try readBad(a, none));
}

/// The language server's manifest with `from` replaced by `to`.
fn changed(arena: std.mem.Allocator, from: []const u8, to: []const u8) ![]const u8 {
    const text = @embedFile("manifests/zls.riptide_package");
    const at = std.mem.find(u8, text, from) orelse return error.TestUnexpectedResult;
    return std.mem.concat(arena, u8, &.{ text[0..at], to, text[at + from.len ..] });
}

test "what keeps a manifest from being read" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const cases = [_]struct { []const u8, []const u8, []const u8 }{
        .{ "name: \"zls\"", "name: \"Zls\"", "the name \"Zls\" is not" },
        .{ "name: \"zls\"", "", "package has no name" },
        .{ "version: \"0.17.1\"", "version: \"0.17\"", "the version \"0.17\" is not" },
        .{ "riptide: \"0.1.0\"", "", "package has no riptide" },
        .{ "license: \"MIT\"", "license: \"\"", "license is empty" },
        .{ "url: \"https://github.com/zigtools/zls/releases/download/0.17.1/zls-x86_64-windows.zip\"", "url: \"http://github.com/zls.zip\"", "is not https://" },
        .{ "4944ca5a49d77f9728ed3e30eb052e91e102daab4f70c8a2399e12fabe86533f", "4944ca5a", "sha256 is not 64" },
        .{ "size: 4884740", "size: 0", "the size is 0" },
        .{ "size: 4884740", "size: big", "is not a number" },
        .{ "format: \"zip\"", "format: \"tar\"", "neither zip nor file" },
        .{ "platform: \"aarch64-windows\"", "platform: \"x86_64-windows\"", "a second download for x86_64-windows" },
        .{ "platform: \"x86_64-windows\"", "platform: \"windows\"", "is neither ARCH-OS" },
        .{ "command: \"zls.exe\"", "command: \"..\\\\zls.exe\"", "not a path inside" },
        .{ "command: \"zls.exe\"", "command: \"C:/zls.exe\"", "not a path inside" },
        .{ "file_endings: { \"zig\" \"zon\" }", "file_endings: { \".zig\" }", "the file ending \".zig\"" },
        .{ "file_endings: { \"zig\" \"zon\" }", "", "no file_endings" },
        .{ "language_server:", "server:", "it gives nothing" },
        .{ "package:", "pkg:", "no package" },
    };
    for (cases) |c| {
        const why = try readBad(a, try changed(a, c[0], c[1]));
        if (std.mem.find(u8, why, c[2]) == null) {
            std.debug.print("{s} -> {s}: {s}\n", .{ c[0], c[1], why });
            return error.TestUnexpectedResult;
        }
    }
    // two packages
    const two = try std.mem.concat(a, u8, &.{ @embedFile("manifests/zls.riptide_package"), @embedFile("manifests/theme.riptide_package") });
    try testing.expect(std.mem.find(u8, try readBad(a, two), "more than one package") != null);
    // the line of a problem
    const r = try Manifest.read(a, try changed(a, "size: 4884740", "size: 0"));
    try testing.expectEqual(16, r.bad.line);
}

test "the rules of fields" {
    try testing.expect(rules.isName("zls"));
    try testing.expect(rules.isName("tree-sitter-c3"));
    try testing.expect(!rules.isName("3d"));
    try testing.expect(!rules.isName("a_b"));
    try testing.expect(rules.isPlatform("x86_64-windows"));
    try testing.expect(!rules.isPlatform("x86_64-"));
    try testing.expect(rules.isHttpsUrl("https://example.com/a"));
    try testing.expect(!rules.isHttpsUrl("https://example.com/"));
    try testing.expect(!rules.isHttpsUrl("https:///a"));
    try testing.expect(!rules.isHttpsUrl("https://example.com/a b"));
    try testing.expect(rules.isInnerPath("bin/clangd.exe"));
    try testing.expect(rules.isInnerPath("bin\\clangd.exe"));
    try testing.expect(!rules.isInnerPath("bin/../../x"));
    try testing.expect(!rules.isInnerPath("/x"));
    try testing.expect(!rules.isInnerPath("bin//x"));
    const not_hex: [64]u8 = @splat('z');
    try testing.expect(rules.parseSha256(&not_hex) == null);
}
