//! The Terminal tabs' sessions as data (#787): the shell and its screen go
//! over as they are (`running.zig`). What the mouse is doing begins again.

const std = @import("std");
const vt = @import("rstd").vt;
const running = @import("running.zig");
const Profiles = @import("../terminal/Profiles.zig");
const Pty = @import("../terminal/Pty.zig");
const Terminals = @import("../terminal/Terminals.zig");

const Allocator = std.mem.Allocator;

pub const Session = struct {
    tab: u64 = 0,
    number: usize = 0,
    exit: ?u32 = null,
    failed: bool = false,
    scroll: usize = 0,
    selection: ?vt.Selection = null,
    command: []const u8 = "",
    title: []const u8 = "",
    cwd: []const u8 = "",
    env: []const Pty.Var = &.{},
    agent: ?Profiles.Agent = null,
    rerun: bool = true,
    seen: Terminals.Session.Mark = .{ .total = 0, .count = 0 },
    seen_version: u64 = 0,
    /// The output not drawn yet.
    output: []const u8 = "",
};

pub const Saved = struct {
    list: []const Session = &.{},
    keys_tab: u64 = 0,
    agent_tab: u64 = 0,
    behind: bool = false,
    wrote: @FieldType(Terminals, "wrote") = null,

    pub fn take(giver: *running.Giver, t: *const Terminals) Allocator.Error!Saved {
        const list = try giver.arena.alloc(Session, t.list.items.len);
        for (list, t.list.items) |*to, s| to.* = .{
            .tab = s.tab,
            .number = try giver.terminal(.{ .pty = s.pty, .screen = s.screen }),
            .exit = s.exit,
            .failed = s.failed,
            .scroll = s.scroll,
            .selection = s.selection,
            .command = s.command,
            .title = s.title,
            .cwd = s.cwd,
            .env = s.env,
            .agent = s.agent,
            .rerun = s.rerun,
            .seen = s.seen,
            .seen_version = s.seen_version,
            .output = s.output.items[s.drawn..],
        };
        return .{ .list = list, .keys_tab = t.keys_tab, .agent_tab = t.agent_tab, .behind = t.behind, .wrote = t.wrote };
    }

    pub fn put(self: *const Saved, taker: *running.Taker, t: *Terminals) running.Error!void {
        const gpa = t.gpa;
        for (self.list) |*x| {
            const handed = try taker.terminal(x.number);
            const s = try t.adopt(x.tab, handed.screen, handed.pty);
            s.exit = x.exit;
            s.failed = x.failed;
            s.scroll = x.scroll;
            s.selection = x.selection;
            s.command = try gpa.dupe(u8, x.command);
            s.title = try gpa.dupe(u8, x.title);
            s.cwd = try gpa.dupe(u8, x.cwd);
            s.env = try Terminals.dupeEnv(gpa, x.env);
            s.agent = x.agent;
            s.rerun = x.rerun;
            s.seen = x.seen;
            s.seen_version = x.seen_version;
            try s.output.appendSlice(gpa, x.output);
        }
        t.keys_tab = self.keys_tab;
        t.agent_tab = self.agent_tab;
        t.behind = self.behind;
        t.wrote = self.wrote;
    }
};
