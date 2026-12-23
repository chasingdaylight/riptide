//! The agent's slash commands in the Agent view's prompt (#538; "Slash
//! Commands" of the Agent Client Protocol, schema 1.39.1): while the
//! prompt's text is `/` and the start of a name, the commands it may be,
//! listed above the prompt, a click or Tab completing it; and once the
//! name is whole, that command with the hint for its input. A command is
//! sent as any prompt is, which is what the protocol has a client do.

const std = @import("std");
const rstd = @import("rstd");

const Allocator = std.mem.Allocator;
const Command = rstd.acp.updates.Command;

/// The most commands listed at once.
pub const max_listed = 8;

/// The indexes in `all` of the commands the prompt `text` may mean, in the
/// agent's order.
pub fn matches(arena: Allocator, all: []const Command, text: []const u8) Allocator.Error![]const usize {
    if (text.len == 0 or text[0] != '/') return &.{};
    const typed = text[1..];
    const end = std.mem.findAny(u8, typed, " \n");
    var out: std.ArrayList(usize) = .empty;
    for (all, 0..) |c, i| {
        if (out.items.len == max_listed) break;
        const yes = if (end) |e| std.mem.eql(u8, c.name, typed[0..e]) else std.ascii.startsWithIgnoreCase(c.name, typed);
        if (yes) try out.append(arena, i);
    }
    return out.items;
}

/// The command as its row says it: its name and the hint for its input.
pub fn label(arena: Allocator, c: Command) Allocator.Error![]const u8 {
    const hint = c.hint orelse return arena.print("/{s}", .{c.name});
    return arena.print("/{s} [{s}]", .{ c.name, hint });
}

/// The prompt's text for the command, a space after it for its input.
pub fn completed(arena: Allocator, c: Command) Allocator.Error![]const u8 {
    return arena.print("/{s}{s}", .{ c.name, if (c.hint != null) " " else "" });
}

test {
    _ = @import("_test/slash.zig");
    _ = @import("_test/updates.zig");
}
