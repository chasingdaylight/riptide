//! The Terminal view's profiles (#354, #382), as Windows Terminal has
//! them: named command lines, those found installed (`detect.zig`), those
//! of installed packages (#692) and the user's own, one of them the default; and the lines a terminal keeps
//! above its screen. The user's file keeps the user's profiles, the
//! default's name and the lines:
//! `terminal_profile: {name: "Zsh", command: "C:/msys64/usr/bin/zsh.exe -l"}`,
//! `terminal_default_profile: "Git Bash"`, `terminal_scrollback: 5000`;
//! and the console host of the terminals started from then on:
//! `terminal_host: server` (rstd's, in this process; the default),
//! `packaged` (Microsoft's, beside `riptide.exe`) or `system` (Windows' own).
//! A user's profile named as a found one takes its place, and a found one a
//! package's. A profile that
//! runs a coding agent (#457) names its kind:
//! `terminal_profile: {name: "Claude Code", command: "claude", agent: "claude"}`.

const std = @import("std");
const metadesk = @import("rstd").metadesk;
const Pty = @import("Pty.zig");
const settings_text = @import("../settings_text.zig");

const Allocator = std.mem.Allocator;
const Node = metadesk.Node;
const Profiles = @This();

/// The coding agents a profile may run, whose tabs are given what they
/// need to find the window.
pub const Agent = enum { claude, opencode };

pub const Host = Pty.Host;

pub const Profile = struct {
    name: []const u8,
    command: []const u8,
    /// The agent it runs; null for a shell.
    agent: ?Agent = null,
    /// The variables added to its environment (#815); none for the user's own.
    env: []const Pty.Var = &.{},
};

/// The lines kept where the user's file sets none.
pub const default_scrollback = 2000;
/// The console host where the user's file names none (#576).
pub const default_host: Host = .server;
/// The most lines kept, Windows Terminal's most for `historySize`.
pub const max_scrollback = 32767;
/// The profile where none is found.
pub const fallback: Profile = .{ .name = "Command Prompt", .command = "cmd.exe" };

gpa: Allocator,
/// Those found installed, in the order the default is looked for; the
/// window's, which outlive these.
found: []const Profile = &.{},
/// The installed packages', which `packages.zig` keeps.
packaged: []const Profile = &.{},
/// The user's own; the strings are these settings'.
own: std.ArrayList(Profile) = .empty,
/// The default's name; empty for the first profile.
default_name: []const u8 = "",
/// The user's `terminal_scrollback`; null where the file sets none.
scrollback: ?usize = null,
host: Host = default_host,

pub fn init(gpa: Allocator) Profiles {
    return .{ .gpa = gpa };
}

pub fn deinit(self: *Profiles) void {
    for (self.own.items) |p| self.free(p);
    self.own.deinit(self.gpa);
    self.gpa.free(self.default_name);
}

fn free(self: *Profiles, p: Profile) void {
    self.gpa.free(p.name);
    self.gpa.free(p.command);
}

/// The lines a terminal started now keeps above its screen.
pub fn lines(self: *const Profiles) usize {
    return self.scrollback orelse default_scrollback;
}

/// The host a terminal started now is given; none for the packaged one, so
/// that Windows' own takes its place where its files are not there.
pub fn hostWanted(self: *const Profiles) ?Host {
    return if (self.host == .packaged) null else self.host;
}

/// Sets the host from its name; other text changes nothing.
pub fn setHost(self: *Profiles, text: []const u8) void {
    self.host = std.meta.stringToEnum(Host, std.mem.trim(u8, text, " ")) orelse return;
}

fn named(list: []const Profile, name: []const u8) ?Profile {
    for (list) |p| if (std.mem.eql(u8, p.name, name)) return p;
    return null;
}

/// The profile named `name`: the user's, else one found, else a package's.
pub fn find(self: *const Profiles, name: []const u8) ?Profile {
    return named(self.own.items, name) orelse named(self.found, name) orelse named(self.packaged, name);
}

/// Every profile: those found and the packages', but those that another
/// takes the place of (`find`), then the user's.
pub fn all(self: *const Profiles, arena: Allocator) Allocator.Error![]const Profile {
    var out: std.ArrayList(Profile) = .empty;
    for (self.found) |p| if (named(self.own.items, p.name) == null) try out.append(arena, p);
    for (self.packaged) |p| {
        if (named(self.own.items, p.name) == null and named(self.found, p.name) == null) try out.append(arena, p);
    }
    try out.appendSlice(arena, self.own.items);
    return out.items;
}

/// The profile named the default, else the first found, else the user's
/// first, else `fallback`.
pub fn default(self: *const Profiles) Profile {
    if (self.default_name.len != 0) if (self.find(self.default_name)) |p| return p;
    if (self.found.len != 0) return self.find(self.found[0].name) orelse self.found[0];
    if (self.own.items.len != 0) return self.own.items[0];
    return fallback;
}

/// The command line of a Terminal tab's expression: the default's for
/// none, a profile's for its name, else the expression itself.
pub fn commandOf(self: *const Profiles, expr: []const u8) []const u8 {
    if (expr.len == 0) return self.default().command;
    if (self.find(expr)) |p| return p.command;
    return expr;
}

/// The variables a Terminal tab's expression adds to the environment: its profile's.
pub fn envOf(self: *const Profiles, expr: []const u8) []const Pty.Var {
    if (expr.len == 0) return self.default().env;
    const p = self.find(expr) orelse return &.{};
    return p.env;
}

/// The agent a Terminal tab's expression runs: its profile's.
pub fn agentOf(self: *const Profiles, expr: []const u8) ?Agent {
    if (expr.len == 0) return self.default().agent;
    const p = self.find(expr) orelse return null;
    return p.agent;
}

/// Whether a profile runs an agent.
pub fn hasAgent(self: *const Profiles) bool {
    for (self.own.items) |p| if (p.agent != null) return true;
    outer: for (self.found) |p| {
        if (p.agent == null) continue;
        // a user's profile of its name takes its place
        for (self.own.items) |o| if (std.mem.eql(u8, o.name, p.name)) continue :outer;
        return true;
    }
    return false;
}

/// The profiles that run agents, as `all` gives them.
pub fn agents(self: *const Profiles, arena: Allocator) Allocator.Error![]const Profile {
    var out: std.ArrayList(Profile) = .empty;
    for (try self.all(arena)) |p| if (p.agent != null) try out.append(arena, p);
    return out.items;
}

/// The profile's name a Terminal tab shows for its expression; null for a
/// command line of its own.
pub fn nameOf(self: *const Profiles, expr: []const u8) ?[]const u8 {
    if (expr.len == 0) return self.default().name;
    if (self.find(expr)) |p| return p.name;
    return null;
}

pub fn addProfile(self: *Profiles, name: []const u8, command: []const u8) Allocator.Error!void {
    try self.own.ensureUnusedCapacity(self.gpa, 1);
    self.own.appendAssumeCapacity(try self.dupe(name, command));
}

pub fn setProfile(self: *Profiles, i: usize, name: []const u8, command: []const u8) Allocator.Error!void {
    var p = try self.dupe(name, command);
    p.agent = self.own.items[i].agent;
    self.free(self.own.items[i]);
    self.own.items[i] = p;
}

pub fn removeProfile(self: *Profiles, i: usize) void {
    self.free(self.own.orderedRemove(i));
}

fn dupe(self: *Profiles, name: []const u8, command: []const u8) Allocator.Error!Profile {
    const n = try self.gpa.dupe(u8, std.mem.trim(u8, name, " "));
    errdefer self.gpa.free(n);
    return .{ .name = n, .command = try self.gpa.dupe(u8, std.mem.trim(u8, command, " ")) };
}

pub fn setDefault(self: *Profiles, name: []const u8) Allocator.Error!void {
    const owned = try self.gpa.dupe(u8, std.mem.trim(u8, name, " "));
    self.gpa.free(self.default_name);
    self.default_name = owned;
}

/// Sets the lines kept from `text`, a number up to `max_scrollback`;
/// empty for the default. Other text changes nothing.
pub fn setScrollback(self: *Profiles, text: []const u8) void {
    const t = std.mem.trim(u8, text, " ");
    if (t.len == 0) {
        self.scrollback = null;
        return;
    }
    const n = std.fmt.parseInt(usize, t, 10) catch return;
    self.scrollback = @min(n, max_scrollback);
}

/// Reads the settings of the user file's `text`.
pub fn read(self: *Profiles, text: []const u8) Allocator.Error!void {
    var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const parsed = try metadesk.parseText(arena, "", text);
    if (try settings_text.value(arena, parsed.root, "terminal_default_profile")) |v| try self.setDefault(v);
    if (try settings_text.value(arena, parsed.root, "terminal_scrollback")) |v| self.setScrollback(v);
    if (try settings_text.value(arena, parsed.root, "terminal_host")) |v| self.setHost(v);
    var it = parsed.root.first;
    while (it) |c| : (it = c.next) {
        if (!std.mem.eql(u8, c.string, "terminal_profile")) continue;
        const name = try settings_text.value(arena, c, "name") orelse continue;
        try self.addProfile(name, try settings_text.value(arena, c, "command") orelse "");
        const kind = try settings_text.value(arena, c, "agent") orelse "";
        self.own.items[self.own.items.len - 1].agent = std.meta.stringToEnum(Agent, kind);
    }
}

/// The settings as config text; empty where the user set none.
pub fn write(self: *const Profiles, gpa: Allocator) Allocator.Error![]u8 {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var parts: std.ArrayList([]const u8) = .empty;
    if (self.default_name.len != 0) try parts.append(arena, try settings_text.setting(arena, "terminal_default_profile", self.default_name));
    if (self.scrollback) |n| try parts.append(arena, try settings_text.setting(arena, "terminal_scrollback", try arena.print("{d}", .{n})));
    if (self.host != default_host) try parts.append(arena, try settings_text.setting(arena, "terminal_host", @tagName(self.host)));
    for (self.own.items) |p| {
        const n = try Node.new(arena, null, "terminal_profile");
        _ = try Node.new(arena, try Node.new(arena, n, "name"), p.name);
        _ = try Node.new(arena, try Node.new(arena, n, "command"), p.command);
        if (p.agent) |a| _ = try Node.new(arena, try Node.new(arena, n, "agent"), @tagName(a));
        try parts.append(arena, try metadesk.text(arena, n));
    }
    return std.mem.concat(gpa, u8, parts.items);
}
