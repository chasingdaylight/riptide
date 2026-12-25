//! A Zig build's steps, as `zig build -l` lists them: a line each, two
//! spaces, the step's name with ` (default)` after the default one, and
//! its description (`printSteps`, `lib/compiler/Maker/ScannedConfig.zig`
//! of Zig 0.17.1).

const std = @import("std");

const Allocator = std.mem.Allocator;

pub const Step = struct {
    name: []const u8,
    description: []const u8,
    default: bool = false,
};

const default_mark = "(default)";

/// The steps of `text`, the output of `zig build -l`, in `arena`; lines that
/// list no step are passed over.
pub fn parse(arena: Allocator, text: []const u8) Allocator.Error![]const Step {
    var out: std.ArrayList(Step) = .empty;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trimEnd(u8, raw, "\r");
        if (!std.mem.startsWith(u8, line, "  ") or line.len < 3 or line[2] == ' ') continue;
        const rest = line[2..];
        const name_end = std.mem.findScalar(u8, rest, ' ') orelse rest.len;
        var after = std.mem.trimStart(u8, rest[name_end..], " ");
        const default = std.mem.startsWith(u8, after, default_mark);
        if (default) after = std.mem.trimStart(u8, after[default_mark.len..], " ");
        try out.append(arena, .{ .name = try arena.dupe(u8, rest[0..name_end]), .description = try arena.dupe(u8, after), .default = default });
    }
    return out.items;
}

/// The arguments that list a build's steps with the Zig `zig`.
pub fn listArgs(zig: []const u8) [3][]const u8 {
    return .{ zig, "build", "-l" };
}
