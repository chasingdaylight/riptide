//! The shells of the Terminal tabs (#297), one per tab: each a pseudo
//! console (`Pty`) whose output draws on a screen (`rstd.vt.Screen`). A
//! shell is started when its tab is first built, keeps running while the
//! tab is hidden, and ends when the tab is closed. Its command line is a
//! profile's (`Profiles`), and the lines it keeps the user's setting.
const std = @import("std");
const vt = @import("rstd").vt;
const Process = @import("../../project/Process.zig");
const panels = @import("../../ui/panels/__root__.zig");
const Profiles = @import("Profiles.zig");
const Pty = @import("Pty.zig");
const input = @import("input.zig");
const core = @import("../../ui/core/__root__.zig");

const Allocator = std.mem.Allocator;
const Terminals = @This();

pub const Session = struct {
    tab: panels.Panel.Id,
    /// In memory of its own, as the shell's host may write into it: it goes
    /// over to the interface's next code with the shell (#787).
    screen: *vt.Screen,
    pty: ?Pty = null,
    /// The shell's exit code once it ended.
    exit: ?u32 = null,
    /// Set when the shell could not be started.
    failed: bool = false,
    /// Lines up from the bottom of the history and the screen.
    scroll: usize = 0,
    /// The text selected with the mouse; output clears it.
    selection: ?vt.Selection = null,
    /// Set while a press that began the selection is held.
    selecting: bool = false,
    /// What the press selected and a drag grows it by.
    unit: vt.Selection.Unit = .cell,
    /// The cell the mouse was last reported at, and the button held, for
    /// a program that asked for the mouse.
    mouse_cell: ?[2]u16 = null,
    mouse_held: ?vt.mouse.Button = null,
    /// When a drag past the view last scrolled it.
    drag_scroll_us: u64 = 0,
    /// When the cursor's blinking began, the last key or output.
    blink_from_us: u64 = 0,
    /// The command line started, and the folder it started in.
    command: []const u8 = "",
    /// What its tab says it runs, for a command an ACP agent ran; empty for
    /// the command line.
    title: []const u8 = "",
    cwd: []const u8 = "",
    /// The variables added to its environment; theirs and the list are this session's.
    env: []const Pty.Var = &.{},
    /// The colors last given the screen, the theme's.
    colors: ?vt.Screen.Colors = null,
    /// The coding agent it runs (#457); null for a shell.
    agent: ?Profiles.Agent = null,
    /// Whether it may be started again; not a command an ACP agent ran (#534).
    rerun: bool = true,
    /// The history and the change count last seen, of a screen that the
    /// console's host writes into itself.
    seen: Mark = .{ .total = 0, .count = 0 },
    seen_version: u64 = 0,
    /// Output taken from the shell, drawn up to `drawn`.
    output: std.ArrayList(u8) = .empty,
    drawn: usize = 0,

    fn deinit(self: *Session, gpa: Allocator) void {
        if (self.pty) |p| p.close();
        self.screen.deinit();
        gpa.destroy(self.screen);
        self.free(gpa);
    }

    /// Frees all but the shell and its screen.
    fn free(self: *Session, gpa: Allocator) void {
        self.output.deinit(gpa);
        gpa.free(self.command);
        gpa.free(self.title);
        gpa.free(self.cwd);
        freeEnv(gpa, self.env);
    }

    /// Before the screen is used, until `letGo`: where the host writes into
    /// it itself it cannot meanwhile, and the scrolled view and the
    /// selection have followed what it wrote before.
    pub fn hold(self: *Session) void {
        const l = self.lock() orelse return;
        l.hold();
        const now = self.mark();
        self.moved(self.seen);
        self.seen = now;
    }

    pub fn letGo(self: *Session) void {
        if (self.lock()) |l| l.letGo();
    }

    fn lock(self: *const Session) ?Pty.Lock {
        return if (self.pty) |p| p.lock else null;
    }

    /// Writes `bytes` to the shell, and shows the bottom of the screen
    /// without a selection.
    pub fn send(self: *Session, bytes: []const u8) Allocator.Error!void {
        if (!self.running() or bytes.len == 0) return;
        try self.tell(bytes);
        self.scroll = 0;
        self.selection = null;
        self.selecting = false;
    }

    /// Gives the shell `bytes` with the view left as it is: a modifier's key
    /// alone, a release.
    pub fn tell(self: *Session, bytes: []const u8) Allocator.Error!void {
        const p = self.pty orelse return;
        if (self.exit == null and bytes.len != 0) try p.write(bytes);
    }

    /// The selected text, in `gpa`; null without a selection.
    pub fn selectedText(self: *const Session, gpa: Allocator) Allocator.Error!?[]u8 {
        const sel = self.selection orelse return null;
        return try sel.text(gpa, self.screen);
    }

    /// The history's count of lines, before output or a resize moves them.
    pub const Mark = struct { total: u64, count: usize };

    pub fn mark(self: *const Session) Mark {
        return .{ .total = self.screen.history.total, .count = self.screen.history.count };
    }

    /// Keeps the lines in view while scrolled up, and the selection on its
    /// lines, as output or a resize since `before` moved them: lines going
    /// into the history keep their places, and those dropped from its top
    /// move the rest up. A selection whose first line was dropped goes.
    fn moved(self: *Session, before: Mark) void {
        const h = &self.screen.history;
        const added: usize = @intCast(h.total -% before.total);
        const dropped = before.count + added - h.count;
        if (self.scroll != 0) self.scroll = @min(self.scroll + added, h.count);
        if (self.selection) |*sel| {
            if (sel.ordered()[0].line < dropped) {
                self.selection = null;
                self.selecting = false;
            } else {
                sel.anchor.line -= dropped;
                sel.head.line -= dropped;
            }
        }
    }

    /// Ends the program if it runs; its exit code comes with a later poll.
    pub fn kill(self: *const Session) void {
        if (self.exit == null) if (self.pty) |p| p.kill();
    }

    pub fn running(self: *const Session) bool {
        return self.pty != null and self.exit == null;
    }
};

/// The most output of a shell drawn in one frame, so that a flood of it does
/// not keep the window from answering (#664).
pub const frame_output = 256 * 1024;

gpa: Allocator,
list: std.ArrayList(*Session) = .empty,
/// The profiles and the lines kept, the user's settings.
profiles: Profiles,
/// Given by the window; none in tests that start no shell.
starter: ?Pty.Starter = null,
wake: ?Process.Wake = null,
/// The terminal tab that had the keyboard at the last build; 0 for none.
keys_tab: panels.Panel.Id = 0,
/// The agent's tab that last had the keyboard; 0 for none.
agent_tab: panels.Panel.Id = 0,
/// Whether output waits to be drawn by the next frame (`frame_output`).
behind: bool = false,
/// Whose program wrote to its screen since this was last read and cleared
/// (`disk_changes.zig`); an agent's before a shell's.
wrote: ?enum { shell, agent } = null,
/// The time of the frame, as the window gives it, for the cursor's blinking.
now_us: u64 = 0,
/// How long the cursor shows and hides when it blinks, as Windows sets the
/// caret's (`GetCaretBlinkTime`); 0 for a cursor that does not blink.
blink_ms: u32 = 530,

pub fn init(gpa: Allocator) Terminals {
    return .{ .gpa = gpa, .profiles = .init(gpa) };
}

pub fn deinit(self: *Terminals) void {
    self.profiles.deinit();
    for (self.list.items) |s| {
        s.deinit(self.gpa);
        self.gpa.destroy(s);
    }
    self.list.deinit(self.gpa);
}

pub fn of(self: *const Terminals, tab: panels.Panel.Id) ?*Session {
    for (self.list.items) |s| if (s.tab == tab) return s;
    return null;
}

/// What a session starts: a whole command line, in a folder, with
/// variables added to its environment, running an agent or a shell.
pub const Start = struct {
    command: []const u8,
    title: []const u8 = "",
    cwd: []const u8 = "",
    env: []const Pty.Var = &.{},
    agent: ?Profiles.Agent = null,
    rerun: bool = true,
};

/// The session of `tab`, with `start` started on a screen of `size`,
/// keeping the lines the settings say; `failed` is set if it could not be
/// started.
pub fn open(self: *Terminals, tab: panels.Panel.Id, size: Pty.Size, start_with: Start) Allocator.Error!*Session {
    const s = try self.gpa.create(Session);
    errdefer self.gpa.destroy(s);
    const screen = try self.gpa.create(vt.Screen);
    errdefer self.gpa.destroy(screen);
    screen.* = try .init(self.gpa, size.columns, size.rows, self.profiles.lines());
    errdefer screen.deinit();
    s.* = .{ .tab = tab, .screen = screen };
    s.command = try self.gpa.dupe(u8, start_with.command);
    errdefer self.gpa.free(s.command);
    s.title = try self.gpa.dupe(u8, start_with.title);
    errdefer self.gpa.free(s.title);
    s.cwd = try self.gpa.dupe(u8, start_with.cwd);
    errdefer self.gpa.free(s.cwd);
    s.env = try dupeEnv(self.gpa, start_with.env);
    errdefer freeEnv(self.gpa, s.env);
    s.agent = start_with.agent;
    s.rerun = start_with.rerun;
    try self.list.append(self.gpa, s);
    // the newest agent's tab is the last one until another has the focus,
    // though another tab took the focus before it was drawn focused (#485)
    if (s.agent != null) self.agent_tab = tab;
    try self.start(s);
    return s;
}

/// A session of `tab` with a screen and a shell that an earlier interface
/// opened, the rest of it to be set (#787).
pub fn adopt(self: *Terminals, tab: panels.Panel.Id, screen: *vt.Screen, pty: ?Pty) Allocator.Error!*Session {
    const s = try self.gpa.create(Session);
    errdefer self.gpa.destroy(s);
    s.* = .{ .tab = tab, .screen = screen, .pty = pty };
    try self.list.append(self.gpa, s);
    return s;
}

/// Forgets the sessions, whose shells and screens another interface has now.
pub fn letGo(self: *Terminals) void {
    for (self.list.items) |s| {
        s.free(self.gpa);
        self.gpa.destroy(s);
    }
    self.list.clearRetainingCapacity();
}

/// Starts the shell of `s` again, on a cleared screen, if it ended.
pub fn restart(self: *Terminals, s: *Session) Allocator.Error!void {
    if (s.running() or !s.rerun) return;
    if (s.pty) |p| p.close();
    s.pty = null;
    s.exit = null;
    s.failed = false;
    s.scroll = 0;
    s.selection = null;
    s.selecting = false;
    s.screen.reset();
    s.screen.history.clear();
    s.screen.version +%= 1;
    try self.start(s);
}

fn start(self: *Terminals, s: *Session) Allocator.Error!void {
    const st = self.starter orelse {
        s.failed = true;
        return;
    };
    s.seen = s.mark();
    s.seen_version = s.screen.version;
    const on: Pty.On = .{ .size = .{ .columns = s.screen.columns, .rows = s.screen.rows }, .host = self.profiles.hostWanted(), .screen = s.screen };
    s.pty = st.open(self.gpa, s.command, s.cwd, s.env, on, self.wake) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CannotStart => blk: {
            s.failed = true;
            break :blk null;
        },
    };
    // rstd's console server takes records in any mode, and gives the
    // program what its modes ask for
    s.screen.win32_keys = if (s.pty) |p| (if (p.lock != null) .always else .asked) else .off;
}

pub fn dupeEnv(gpa: Allocator, env: []const Pty.Var) Allocator.Error![]const Pty.Var {
    const out = try gpa.alloc(Pty.Var, env.len);
    var n: usize = 0;
    errdefer freeEnv(gpa, out[0..n]);
    for (env, out) |v, *o| {
        const name = try gpa.dupe(u8, v.name);
        errdefer gpa.free(name);
        o.* = .{ .name = name, .value = try gpa.dupe(u8, v.value) };
        n += 1;
    }
    return out;
}

fn freeEnv(gpa: Allocator, env: []const Pty.Var) void {
    for (env) |v| {
        gpa.free(v.name);
        gpa.free(v.value);
    }
    gpa.free(env);
}

/// The agent's tab that last had the keyboard, if it is still open.
pub fn lastAgent(self: *const Terminals) ?*Session {
    if (self.agent_tab == 0) return null;
    return self.of(self.agent_tab);
}

/// Gives the screen of `s`, and its shell, a new size. A new width wraps
/// the lines again (reflow): the selection and the line at the top of the
/// view, when it is scrolled up, keep to their text, or the selection goes
/// if its text left the history.
pub fn resize(s: *Session, size: Pty.Size) Allocator.Error!void {
    const screen = s.screen;
    // only this thread changes it
    if (size.columns == screen.columns and size.rows == screen.rows) return;
    s.hold();
    defer {
        s.seen = s.mark();
        s.letGo();
    }
    var ends: ?[2]vt.Screen.Pin = null;
    if (s.selection) |sel| {
        const a = try screen.pin(sel.anchor);
        errdefer screen.unpin(a);
        ends = .{ a, try screen.pin(sel.head) };
    }
    defer if (ends) |e| for (e) |p| screen.unpin(p);
    var top: ?vt.Screen.Pin = null;
    if (s.scroll != 0) top = try screen.pin(.{ .line = screen.history.count -| s.scroll, .column = 0 });
    defer if (top) |p| screen.unpin(p);
    if (s.lock()) |l| {
        // the host's to do, and the pins hold meanwhile
        l.letGo();
        defer l.hold();
        s.pty.?.resize(size);
    }
    try screen.resize(size.columns, size.rows);
    if (top) |p| s.scroll = if (screen.pinned(p)) |at| screen.history.count -| at.line else screen.history.count;
    if (ends) |e| {
        s.selection = null;
        if (screen.pinned(e[0])) |anchor| if (screen.pinned(e[1])) |head| {
            s.selection = .{ .anchor = anchor, .head = head };
        };
        if (s.selection == null) s.selecting = false;
    }
    if (s.lock() == null) if (s.pty) |p| p.resize(size);
}

/// Takes what the shells wrote and draws `frame_output` of it at most,
/// answers what they asked the screen, and ends the sessions of tabs that
/// were closed.
pub fn poll(self: *Terminals, tree: *const panels.Tree) Allocator.Error!void {
    self.behind = false;
    var i: usize = 0;
    while (i < self.list.items.len) {
        const s = self.list.items[i];
        if (tree.tabFromId(s.tab) == null) {
            s.deinit(self.gpa);
            self.gpa.destroy(s);
            _ = self.list.orderedRemove(i);
            continue;
        }
        i += 1;
        const p = s.pty orelse continue;
        if (s.exit != null) continue;
        if (s.drawn == s.output.items.len) {
            s.output.clearRetainingCapacity();
            s.drawn = 0;
            try p.take(self.gpa, &s.output);
        }
        const waiting = s.output.items[s.drawn..];
        if (p.lock != null) {
            s.hold();
            defer s.letGo();
            if (s.screen.version != s.seen_version) {
                s.blink_from_us = self.now_us;
                self.noteWrote(s);
            }
            s.seen_version = s.screen.version;
        } else if (waiting.len != 0) {
            const n = @min(waiting.len, frame_output);
            const before = s.mark();
            s.screen.feed(waiting[0..n]);
            s.drawn += n;
            self.noteWrote(s);
            s.moved(before);
            s.blink_from_us = self.now_us;
            var buf: [vt.Screen.max_replies]u8 = undefined;
            try p.write(s.screen.takeReplies(&buf));
        }
        if (s.drawn == s.output.items.len) s.exit = p.exitCode() else self.behind = true;
    }
}

/// `s`'s program wrote to its screen: `wrote` says so until it is read.
fn noteWrote(self: *Terminals, s: *const Session) void {
    if (s.agent != null) self.wrote = .agent else if (self.wrote == null) self.wrote = .shell;
}

/// Gives the keys of `events` to the terminal that had the keyboard at the
/// last build, eating them, or starts its shell again on Return if it ended.
pub fn takeKeys(self: *Terminals, events: *core.EventList, arena: Allocator) Allocator.Error!void {
    if (self.keys_tab == 0) return;
    const s = self.of(self.keys_tab) orelse return;
    var bytes: std.ArrayList(u8) = .empty;
    var seen: input.Seen = .{};
    {
        s.hold();
        defer s.letGo();
        try input.take(arena, events, s.screen, s.selection != null, &bytes, &seen);
    }
    if (seen.typed) s.blink_from_us = self.now_us;
    if (s.running()) try (if (seen.typed) s.send(bytes.items) else s.tell(bytes.items)) else if (seen.enter and s.pty != null) try self.restart(s);
}
