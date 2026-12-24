//! The agents of the Agent Client Protocol that an Agent tab may start
//! (#467): those found on `PATH`, opencode's `opencode acp` and Claude
//! Code's adapter `claude-agent-acp`, and the user's own, named in the
//! user file as a language server is:
//! `agent_client: {name: "opencode", command: "opencode acp"}`. A user's
//! agent named as a found one takes its place. `agents_run_commands: 1`
//! there has RIPTIDE not ask before each command (#554) in a trusted
//! project (`trust.zig`, #588); it is off by default (#683).

const std = @import("std");
const metadesk = @import("rstd").metadesk;
const detect = @import("../../terminal/detect.zig");
const settings_text = @import("../../settings_text.zig");

const Allocator = std.mem.Allocator;
const Node = metadesk.Node;
const Profiles = @This();

pub const Profile = struct { name: []const u8, command: []const u8 };

/// The user file's entry.
pub const setting = "agent_client";
pub const allow_setting = "agents_run_commands";

gpa: Allocator,
/// Those found, the window's, which outlive these.
found: []const Profile = &.{},
/// The user's own; the strings are these settings'.
own: std.ArrayList(Profile) = .empty,
/// The user's `agents_run_commands`: whether the agents of a trusted
/// project run commands without asking.
allow_commands: bool = false,

pub fn init(gpa: Allocator) Profiles {
    return .{ .gpa = gpa };
}

pub fn deinit(self: *Profiles) void {
    for (self.own.items) |p| {
        self.gpa.free(p.name);
        self.gpa.free(p.command);
    }
    self.own.deinit(self.gpa);
}

const programs = [_]struct { name: []const u8, program: []const u8, args: []const u8 }{
    .{ .name = "opencode (ACP)", .program = "opencode.exe", .args = "acp" },
    .{ .name = "Claude Code (ACP)", .program = "claude-agent-acp.exe", .args = "" },
    .{ .name = "Claude Code (ACP)", .program = "claude-agent-acp.cmd", .args = "" },
};

/// The agents found on `PATH`, in `arena`.
pub fn detectAll(arena: Allocator, environ: *const std.process.Environ.Map, exists: detect.Exists) Allocator.Error![]const Profile {
    var out: std.ArrayList(Profile) = .empty;
    outer: for (programs) |p| {
        for (out.items) |o| if (std.mem.eql(u8, o.name, p.name)) continue :outer;
        const file = try detect.onPath(arena, environ, p.program, exists) orelse continue;
        const quoted = if (std.mem.findScalar(u8, file, ' ') != null) try std.mem.concat(arena, u8, &.{ "\"", file, "\"" }) else file;
        try out.append(arena, .{ .name = p.name, .command = if (p.args.len == 0) quoted else try std.mem.concat(arena, u8, &.{ quoted, " ", p.args }) });
    }
    return out.items;
}

/// Every agent: those found but those the user's replace, then the user's.
pub fn all(self: *const Profiles, arena: Allocator) Allocator.Error![]const Profile {
    var out: std.ArrayList(Profile) = .empty;
    outer: for (self.found) |p| {
        for (self.own.items) |o| if (std.mem.eql(u8, o.name, p.name)) continue :outer;
        try out.append(arena, p);
    }
    try out.appendSlice(arena, self.own.items);
    return out.items;
}

/// Whether any agent is known.
pub fn any(self: *const Profiles) bool {
    return self.found.len != 0 or self.own.items.len != 0;
}

/// The agent named `name`, the user's first.
pub fn find(self: *const Profiles, name: []const u8) ?Profile {
    for (self.own.items) |p| if (std.mem.eql(u8, p.name, name)) return p;
    for (self.found) |p| if (std.mem.eql(u8, p.name, name)) return p;
    return null;
}

/// Reads the user file's `text`.
pub fn read(self: *Profiles, text: []const u8) Allocator.Error!void {
    var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const parsed = try metadesk.parseText(arena, "", text);
    if (try settings_text.value(arena, parsed.root, allow_setting)) |v| self.allow_commands = settings_text.flag(v) orelse false;
    var it = parsed.root.first;
    while (it) |c| : (it = c.next) {
        if (!std.mem.eql(u8, c.string, setting)) continue;
        const name = std.mem.trim(u8, try settings_text.value(arena, c, "name") orelse continue, " ");
        const command = std.mem.trim(u8, try settings_text.value(arena, c, "command") orelse continue, " ");
        if (name.len == 0 or command.len == 0) continue;
        try self.own.ensureUnusedCapacity(self.gpa, 1);
        const n = try self.gpa.dupe(u8, name);
        errdefer self.gpa.free(n);
        self.own.appendAssumeCapacity(.{ .name = n, .command = try self.gpa.dupe(u8, command) });
    }
}

/// The user's agents and setting as config text, in `gpa`; empty for none.
pub fn write(self: *const Profiles, gpa: Allocator) Allocator.Error![]u8 {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var parts: std.ArrayList([]const u8) = .empty;
    if (self.allow_commands) try parts.append(arena, try settings_text.setting(arena, allow_setting, "1"));
    for (self.own.items) |p| {
        const n = try Node.new(arena, null, setting);
        _ = try Node.new(arena, try Node.new(arena, n, "name"), p.name);
        _ = try Node.new(arena, try Node.new(arena, n, "command"), p.command);
        try parts.append(arena, try metadesk.text(arena, n));
    }
    return std.mem.concat(gpa, u8, parts.items);
}
