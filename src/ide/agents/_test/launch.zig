//! Tests: Claude Code's `--mcp-config`, opencode's entry, and an argument
//! quoted as the C runtime reads it back.

const std = @import("std");
const launch = @import("../launch.zig");

const testing = std.testing;

// cspell:ignore opencode

test "ide agent launch: the server's JSON for each agent" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expectEqualStrings(
        \\{"mcpServers":{"riptide":{"type":"stdio","command":"C:\\R\\riptide.exe","args":["mcp"]}}}
    , try launch.claudeConfig(arena, "C:\\R\\riptide.exe"));
    try testing.expectEqualStrings(
        \\{"mcp":{"riptide":{"type":"local","command":["C:\\R\\riptide.exe","mcp"]}}}
    , try launch.opencodeEntry(arena, "C:\\R\\riptide.exe"));
}

test "ide agent launch: an argument quoted, quotes and the backslashes before them escaped" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expectEqualStrings("\"plain\"", try launch.quoteArg(arena, "plain"));
    try testing.expectEqualStrings("\"{\\\"a\\\":\\\"C:\\\\x\\\"}\"", try launch.quoteArg(arena, "{\"a\":\"C:\\\\x\"}"));
    // a backslash before a quote doubled, and the quote escaped
    try testing.expectEqualStrings("\"x\\\\\\\"y\"", try launch.quoteArg(arena, "x\\\"y"));
    // backslashes not before a quote stay as they are, the last ones doubled
    try testing.expectEqualStrings("\"a\\b\\\\\"", try launch.quoteArg(arena, "a\\b\\"));
}
