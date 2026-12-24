//! The projects the user trusts (#588; emanspeaks, 2026-12-23): in them,
//! and nowhere else, the user's settings `agents_run_commands` and
//! `agents_control_debugger` let the coding agents act without RIPTIDE
//! asking. Trusting a project only makes the two available there: both are
//! off until the user turns them on (#683; emanspeaks, 2026-12-24).
//! A project is known by its settings file, whose path
//! stands in the user's file, `trusted_projects: {
//! "C:/work/app/default.riptide_project" }`; nothing a project's own file
//! says trusts it. The list is changed by editing the file, or by the
//! shield in the status bar (`trust_button.zig`), which asks first, always.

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

/// The user's file's setting.
pub const setting = "trusted_projects";

/// The question waiting for its answer: the project's settings file, and
/// whether it is to be trusted, or no longer.
pub const Asked = struct { file: []const u8, add: bool };

pub const Trust = struct {
    gpa: Allocator,
    /// The settings files of the projects trusted, absolute, with `/`.
    files: std.ArrayList([]const u8) = .empty,
    asked: ?Asked = null,
    /// A change the user's file does not have, as it could not be written.
    unsaved: bool = false,

    pub fn init(gpa: Allocator) Trust {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *Trust) void {
        self.clear();
        self.files.deinit(self.gpa);
        self.withdraw();
    }

    fn clear(self: *Trust) void {
        for (self.files.items) |f| self.gpa.free(f);
        self.files.clearRetainingCapacity();
    }

    fn withdraw(self: *Trust) void {
        if (self.asked) |a| self.gpa.free(a.file);
        self.asked = null;
    }

    pub fn has(self: *const Trust, file: []const u8) bool {
        return self.indexOf(file) != null;
    }

    fn indexOf(self: *const Trust, file: []const u8) ?usize {
        for (self.files.items, 0..) |f, i| if (samePath(f, file)) return i;
        return null;
    }

    /// Adds the settings file `file`; one not absolute is passed over.
    pub fn add(self: *Trust, file: []const u8) Allocator.Error!void {
        if (!Io.Dir.path.isAbsolute(file)) return;
        const own = try Io.Dir.path.resolveAlloc(self.gpa, &.{file});
        errdefer self.gpa.free(own);
        std.mem.replaceScalar(u8, own, '\\', '/');
        if (self.has(own)) return self.gpa.free(own);
        try self.files.append(self.gpa, own);
    }

    pub fn remove(self: *Trust, file: []const u8) void {
        while (self.indexOf(file)) |i| self.gpa.free(self.files.orderedRemove(i));
    }

    /// The list of the user's file's `text`, in place of the one before.
    pub fn read(self: *Trust, text: []const u8) Allocator.Error!void {
        var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const parsed = try metadesk.parseText(arena, "", text);
        self.clear();
        const n = parsed.root.childFromString(setting) orelse return;
        var it = n.first;
        while (it) |c| : (it = c.next) try self.add(try metadesk.escape.raw(arena, c.string));
    }

    /// The list as config text, in `gpa`; empty for none.
    pub fn write(self: *const Trust, gpa: Allocator) Allocator.Error![]u8 {
        if (self.files.items.len == 0) return gpa.dupe(u8, "");
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const n = try Node.new(arena, null, setting);
        for (self.files.items) |f| _ = try Node.new(arena, n, f);
        return gpa.dupe(u8, try metadesk.text(arena, n));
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
    if (fr.trust.files.items.len == 0) return false;
    var buf: PathBuf = undefined;
    return fr.trust.has(currentFile(fr, &buf) orelse return false);
}

/// Whether the agents control the debugger without being asked about.
pub fn controlAllowed(fr: *const Frame) bool {
    return fr.mcp.allow_control and trusted(fr);
}

/// Whether the agent of `c` runs commands without being asked about: the
/// project is trusted, and is the one the agent was started in.
pub fn commandsAllowed(fr: *const Frame, c: *const Connection) bool {
    if (!fr.acp.profiles.allow_commands) return false;
    const p = if (fr.projects.current) |*p| p else return false;
    return samePath(p.root, c.cwd) and trusted(fr);
}

/// What the user's settings let the agents of a trusted project do
/// without asking; null for nothing.
pub fn allowance(fr: *const Frame) ?[]const u8 {
    if (fr.acp.profiles.allow_commands) return if (fr.mcp.allow_control) "run commands and control the debugger" else "run commands";
    return if (fr.mcp.allow_control) "control the debugger" else null;
}

/// Says once that the project's file sets what only the user's may.
pub fn poll(fr: *Frame) void {
    const p = if (fr.projects.current) |*p| p else return;
    if (p.settings.agent_settings != .found) return;
    p.settings.agent_settings = .said;
    fr.setStatus("Ignored: the project's file lets agents act without asking, which only your own settings can");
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
        "RIPTIDE will ask each time an agent wants to run a command or control the debugger, whatever your settings say."
    else if (allowance(fr)) |what|
        try arena.print("Your settings let coding agents {s} without asking in trusted projects, so they will in this one too, at once.", .{what})
    else
        "You can then let coding agents run commands and control the debugger in it without asking, in User Settings. Until you do, RIPTIDE still asks.";
    const answer = try popup.ask(fr, s, title, try arena.print("{s}\n{s}", .{ asked.file, says }), window) orelse return;
    defer fr.trust.withdraw();
    if (answer == .yes) try change(fr, asked, arena);
}

/// Changes the list as asked, and the user's file with it at once.
fn change(fr: *Frame, asked: Asked, arena: Allocator) Allocator.Error!void {
    try reread(fr);
    if (asked.add) try fr.trust.add(asked.file) else {
        fr.trust.remove(asked.file);
        // what was allowed for a session ends too
        for (fr.acp.tabs.items) |t| if (t.conn) |c| {
            c.commands_allowed = false;
        };
    }
    fr.trust.unsaved = true;
    if (fr.io) |io| if (fr.user_path) |path| {
        if (user_file.save(io, path, try fr.userText(arena))) fr.trust.unsaved = false else |_| {}
    };
    fr.setStatus(if (fr.trust.unsaved)
        "The change holds, but your settings file could not be written"
    else if (!asked.add)
        "The project is no longer trusted"
    else if (allowance(fr)) |what|
        try arena.print("The project is trusted: agents {s} without asking", .{what})
    else
        "The project is trusted: RIPTIDE still asks, until you turn that off in User Settings");
}

/// Reads the list again from the user's file, which may have been edited
/// since; as it is while the file cannot be read.
pub fn reread(fr: *Frame) Allocator.Error!void {
    if (fr.trust.unsaved) return;
    const io = fr.io orelse return;
    var arena_state: std.heap.ArenaAllocator = .init(fr.trust.gpa);
    defer arena_state.deinit();
    const text = try user_file.load(arena_state.allocator(), io, fr.user_path orelse return) orelse return;
    try fr.trust.read(text);
}

/// Reads the list again if `path`, which was saved, is the user's file.
pub fn saved(fr: *Frame, path: []const u8) Allocator.Error!void {
    if (samePath(path, fr.user_path orelse return)) try reread(fr);
}
