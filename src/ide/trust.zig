//! The projects the user trusts (#588; emanspeaks, 2026-12-23): in them,
//! and nowhere else, the user can let the coding agents run commands and
//! control the debugger without RIPTIDE asking. Trusting a project only
//! makes the two settings available there: both are off until the user
//! turns them on (#683), and are the project's own unless the user says
//! that they hold in every trusted project (#685; both emanspeaks,
//! 2026-12-24). A project is known by its settings file, whose path stands
//! in the user's file with what its agents may do:
//! `trusted_projects: { "C:/work/app/default.riptide_project": {
//! agents_run_commands: 1 } }`; nothing a project's own file says trusts it
//! or lets its agents act. The list is changed by editing the file, or by
//! the shield in the status bar (`trust_button.zig`), which asks first,
//! always; the settings in User Settings.

const std = @import("std");
const metadesk = @import("rstd").metadesk;
const popup = @import("popup.zig");
const samePath = @import("../project/__root__.zig").CompileCommands.samePath;
const settings_text = @import("settings_text.zig");
const ui = @import("../ui/__root__.zig");
const user_file = @import("user_file.zig");
const Connection = @import("agents/acp/Connection.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Node = metadesk.Node;
const core = ui.core;

/// The user's file's list.
pub const setting = "trusted_projects";
/// What agents may do, with a project of the list or, beside
/// `every_setting`, for all of them.
pub const commands_setting = "agents_run_commands";
pub const control_setting = "agents_control_debugger";
/// Whether the two hold in every trusted project.
pub const every_setting = "agents_every_trusted_project";

/// What agents do without RIPTIDE asking.
pub const Allow = struct {
    commands: bool = false,
    control: bool = false,

    fn any(self: Allow) bool {
        return self.commands or self.control;
    }

    /// The two settings under `n`, each `default`'s where it has none.
    fn read(arena: Allocator, n: *const Node, default: Allow) Allocator.Error!Allow {
        return .{
            .commands = try readOne(arena, n, commands_setting) orelse default.commands,
            .control = try readOne(arena, n, control_setting) orelse default.control,
        };
    }

    fn readOne(arena: Allocator, n: *const Node, name: []const u8) Allocator.Error!?bool {
        return settings_text.flag(try settings_text.value(arena, n, name) orelse return null) orelse false;
    }

    /// Those that are on as nodes under `n`.
    fn write(self: Allow, arena: Allocator, n: *Node) Allocator.Error!void {
        if (self.commands) _ = try Node.new(arena, try Node.new(arena, n, commands_setting), "1");
        if (self.control) _ = try Node.new(arena, try Node.new(arena, n, control_setting), "1");
    }
};

/// A trusted project: its settings file, absolute, with `/`, and its own
/// settings, which wait while `Trust.every` is on.
pub const Project = struct { file: []const u8, allow: Allow = .{} };

/// The question waiting for its answer: the project's settings file, and
/// whether it is to be trusted, or no longer.
pub const Asked = struct { file: []const u8, add: bool };

pub const Trust = struct {
    gpa: Allocator,
    projects: std.ArrayList(Project) = .empty,
    /// Whether `shared` holds in every trusted project, in place of each
    /// one's own settings; off by default (#685).
    every: bool = false,
    shared: Allow = .{},
    asked: ?Asked = null,
    /// A change the user's file does not have, as it could not be written.
    unsaved: bool = false,

    pub fn init(gpa: Allocator) Trust {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *Trust) void {
        self.clear();
        self.projects.deinit(self.gpa);
        self.withdraw();
    }

    fn clear(self: *Trust) void {
        for (self.projects.items) |p| self.gpa.free(p.file);
        self.projects.clearRetainingCapacity();
    }

    fn withdraw(self: *Trust) void {
        if (self.asked) |a| self.gpa.free(a.file);
        self.asked = null;
    }

    pub fn has(self: *const Trust, file: []const u8) bool {
        return self.indexOf(file) != null;
    }

    fn indexOf(self: *const Trust, file: []const u8) ?usize {
        for (self.projects.items, 0..) |p, i| if (samePath(p.file, file)) return i;
        return null;
    }

    /// Adds the project of the settings file `file`, whose agents may do
    /// `allow`; one not absolute, or there already, is passed over.
    pub fn add(self: *Trust, file: []const u8, allow: Allow) Allocator.Error!void {
        if (!Io.Dir.path.isAbsolute(file)) return;
        const own = try Io.Dir.path.resolveAlloc(self.gpa, &.{file});
        errdefer self.gpa.free(own);
        std.mem.replaceScalar(u8, own, '\\', '/');
        if (self.has(own)) return self.gpa.free(own);
        try self.projects.append(self.gpa, .{ .file = own, .allow = allow });
    }

    /// Takes the project out, and its settings with it.
    pub fn remove(self: *Trust, file: []const u8) void {
        while (self.indexOf(file)) |i| self.gpa.free(self.projects.orderedRemove(i).file);
    }

    /// What the agents of the project of `file` may do; nothing unless it
    /// is trusted.
    pub fn allowed(self: *const Trust, file: []const u8) Allow {
        const i = self.indexOf(file) orelse return .{};
        return if (self.every) self.shared else self.projects.items[i].allow;
    }

    /// The list and settings of the user's file's `text`, in place of those
    /// before. In a file from before the settings were each project's own,
    /// the two stand by themselves: they are then those of each project
    /// listed.
    pub fn read(self: *Trust, text: []const u8) Allocator.Error!void {
        var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const parsed = try metadesk.parseText(arena, "", text);
        const every = try Allow.readOne(arena, parsed.root, every_setting) orelse false;
        const top: Allow = try .read(arena, parsed.root, .{});
        self.clear();
        self.every = every;
        self.shared = if (every) top else .{};
        const default: Allow = if (every) .{} else top;
        const n = parsed.root.childFromString(setting) orelse return;
        var it = n.first;
        while (it) |c| : (it = c.next) try self.add(try metadesk.escape.raw(arena, c.string), try .read(arena, c, default));
    }

    /// The list and settings as config text, in `gpa`; empty for none.
    pub fn write(self: *const Trust, gpa: Allocator) Allocator.Error![]u8 {
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        var parts: std.ArrayList([]const u8) = .empty;
        if (self.every) {
            try parts.append(arena, try settings_text.setting(arena, every_setting, "1"));
            if (self.shared.commands) try parts.append(arena, try settings_text.setting(arena, commands_setting, "1"));
            if (self.shared.control) try parts.append(arena, try settings_text.setting(arena, control_setting, "1"));
        }
        if (self.projects.items.len != 0) {
            const n = try Node.new(arena, null, setting);
            for (self.projects.items) |p| try p.allow.write(arena, try Node.new(arena, n, p.file));
            try parts.append(arena, try metadesk.text(arena, n));
        }
        return std.mem.concat(gpa, u8, parts.items);
    }
};

/// The settings file of the project open, absolute, in `buf`; null
/// without a project, or where its folder is not known.
fn currentFile(fr: *const Frame, buf: []u8) ?[]const u8 {
    const p = if (fr.projects.current) |*p| p else return null;
    var fba: std.heap.FixedBufferAllocator = .init(buf);
    const file = p.settingsPath(fba.allocator()) catch return null;
    if (!Io.Dir.path.isAbsolute(file)) return null;
    return Io.Dir.path.resolveAlloc(fba.allocator(), &.{file}) catch null;
}

/// A longer path is not trusted.
const PathBuf = [4096]u8;

/// Whether the project open is one the user trusts.
pub fn trusted(fr: *const Frame) bool {
    if (fr.trust.projects.items.len == 0) return false;
    var buf: PathBuf = undefined;
    return fr.trust.has(currentFile(fr, &buf) orelse return false);
}

/// What the agents of the project open do without being asked about.
pub fn allowed(fr: *const Frame) Allow {
    if (fr.trust.projects.items.len == 0) return .{};
    var buf: PathBuf = undefined;
    return fr.trust.allowed(currentFile(fr, &buf) orelse return .{});
}

/// Whether the agents control the debugger without being asked about.
pub fn controlAllowed(fr: *const Frame) bool {
    return allowed(fr).control;
}

/// Whether the agent of `c` runs commands without being asked about: the
/// project is trusted, and is the one the agent was started in.
pub fn commandsAllowed(fr: *const Frame, c: *const Connection) bool {
    const p = if (fr.projects.current) |*p| p else return false;
    return samePath(p.root, c.cwd) and allowed(fr).commands;
}

/// `allow` in words; null for nothing.
pub fn words(allow: Allow) ?[]const u8 {
    if (allow.commands) return if (allow.control) "run commands and control the debugger" else "run commands";
    return if (allow.control) "control the debugger" else null;
}

/// Says once that the project's file sets what only the user's may.
pub fn poll(fr: *Frame) void {
    const p = if (fr.projects.current) |*p| p else return;
    if (p.settings.agent_settings != .found) return;
    p.settings.agent_settings = .said;
    fr.setStatus("Ignored: the project's file lets agents act without asking, which only your own settings can");
}

/// A setting that User Settings switches.
pub const Switch = enum { commands, control, every };

/// How `which` stands: for the project open, or for every trusted one.
pub fn isOn(fr: *const Frame, which: Switch) bool {
    const allow = if (fr.trust.every) fr.trust.shared else allowed(fr);
    return switch (which) {
        .commands => allow.commands,
        .control => allow.control,
        .every => fr.trust.every,
    };
}

/// Turns `which` on or off, and changes the user's file at once; false
/// where it is not turned on, as no trusted project is open. `every` starts
/// from the settings of the project open, and leaves each its own when it
/// is turned off.
pub fn set(fr: *Frame, which: Switch, on: bool, arena: Allocator) Allocator.Error!bool {
    try reread(fr);
    const t = &fr.trust;
    var buf: PathBuf = undefined;
    const i = if (currentFile(fr, &buf)) |file| t.indexOf(file) else null;
    if (on and i == null) return false;
    const own: ?*Allow = if (i) |n| &t.projects.items[n].allow else null;
    const target = if (t.every) &t.shared else own;
    switch (which) {
        .commands => if (target) |a| {
            a.commands = on;
        },
        .control => if (target) |a| {
            a.control = on;
        },
        .every => if (t.every != on) {
            t.shared = if (on) (own orelse return false).* else .{};
            t.every = on;
        },
    }
    try store(fr, arena);
    return true;
}

/// Asks whether to trust the project open, or no longer to.
pub fn ask(fr: *Frame) Allocator.Error!void {
    var buf: PathBuf = undefined;
    const file = currentFile(fr, &buf) orelse return;
    const own = try fr.trust.gpa.dupe(u8, file);
    fr.trust.withdraw();
    fr.trust.asked = .{ .file = own, .add = !fr.trust.has(file) };
}

/// Asks the question `ask` left over `window` (from `popup.build`), while
/// its project is the one open; Yes changes the list.
pub fn build(fr: *Frame, s: *core.State, window: core.Bounds) core.Error!void {
    const asked = fr.trust.asked orelse return;
    var buf: PathBuf = undefined;
    const now = currentFile(fr, &buf);
    if (now == null or !samePath(now orelse "", asked.file)) return fr.trust.withdraw();
    const arena = s.buildArena();
    const title = if (asked.add) "Trust this project?" else "Stop trusting this project?";
    const says = if (!asked.add)
        if (!fr.trust.every and allowed(fr).any())
            "RIPTIDE will ask each time an agent wants to run a command or control the debugger in it. What you let its agents do is forgotten."
        else
            "RIPTIDE will ask each time an agent wants to run a command or control the debugger in it."
    else if (words(fr.trust.shared)) |what|
        try arena.print("Your settings let coding agents {s} without asking in every trusted project, so they will in this one too, at once.", .{what})
    else
        "You can then let coding agents run commands and control the debugger in it without asking, in User Settings. Until you do, RIPTIDE still asks.";
    const answer = try popup.ask(fr, s, title, try arena.print("{s}\n{s}", .{ asked.file, says }), window) orelse return;
    defer fr.trust.withdraw();
    if (answer == .yes) try change(fr, asked, arena);
}

/// Changes the list as asked, and the user's file with it at once.
fn change(fr: *Frame, asked: Asked, arena: Allocator) Allocator.Error!void {
    try reread(fr);
    if (asked.add) try fr.trust.add(asked.file, .{}) else {
        fr.trust.remove(asked.file);
        // what was allowed for a session ends too
        for (fr.acp.tabs.items) |t| if (t.conn) |c| {
            c.commands_allowed = false;
        };
    }
    try store(fr, arena);
    if (fr.trust.unsaved) return;
    fr.setStatus(if (!asked.add)
        "The project is no longer trusted"
    else if (words(allowed(fr))) |what|
        try arena.print("The project is trusted: agents {s} without asking", .{what})
    else
        "The project is trusted: RIPTIDE still asks, until you turn that off in User Settings");
}

/// Writes the user's file, and says so where it cannot.
fn store(fr: *Frame, arena: Allocator) Allocator.Error!void {
    fr.trust.unsaved = true;
    if (fr.io) |io| if (fr.user_path) |path| {
        if (user_file.save(io, path, try fr.userText(arena))) fr.trust.unsaved = false else |_| {}
    };
    if (fr.trust.unsaved) fr.setStatus("The change holds, but your settings file could not be written");
}

/// Reads the list and settings again from the user's file, which may have
/// been edited since; as they are while the file cannot be read.
pub fn reread(fr: *Frame) Allocator.Error!void {
    if (fr.trust.unsaved) return;
    const io = fr.io orelse return;
    var arena_state: std.heap.ArenaAllocator = .init(fr.trust.gpa);
    defer arena_state.deinit();
    const text = try user_file.load(arena_state.allocator(), io, fr.user_path orelse return) orelse return;
    try fr.trust.read(text);
}

/// Reads them again if `path`, which was saved, is the user's file.
pub fn saved(fr: *Frame, path: []const u8) Allocator.Error!void {
    if (samePath(path, fr.user_path orelse return)) try reread(fr);
}
