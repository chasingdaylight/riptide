//! The sessions of a debug adapter that go on together (#552), one for each
//! target launched or process attached to, kept to the way of RIPTIDE's own
//! engine: they run together, and a stop of one stops them all, those that
//! run being paused for it. The views and the commands on a thread are of
//! one session, the last that stopped or the one whose thread was selected.
//! A stop that comes while another is shown is kept, and shown in place of
//! the next run, as the engine gives the events it had queued.

const std = @import("std");
const debug = @import("../../debug/__root__.zig");
const Debugger = @import("Debugger.zig");

const Allocator = std.mem.Allocator;
const Session = debug.dap.Session;
const Event = debug.engine.Event;
const Handle = debug.engine.Handle;

const Member = struct {
    session: *Session,
    /// It was asked to pause for another's stop.
    held: bool = false,
    /// It stopped by itself while another's stop was shown.
    unseen: bool = false,
};

/// What the debugger keeps of its sessions.
pub const Link = struct {
    gpa: Allocator,
    /// The one the views and the commands on a thread are of; null for none
    /// at all.
    session: ?*Session = null,
    members: std.ArrayList(Member) = .empty,
    /// The number of the last session started.
    last_number: u32 = 0,
    /// A stop is shown: no session is to run.
    holding: bool = false,
    /// A launch waits for the sessions to end: with a stop at the entry
    /// point where true.
    relaunch: ?bool = null,
    /// The sessions, by number, whose debuggee was let go: its end is not
    /// the program's.
    detached: std.ArrayList(u32) = .empty,
    /// The session, by number, a run to a line is of; 0 for all.
    run_to: u32 = 0,
    /// How RIPTIDE's own adapter is started (`riptide dap dbgeng`): this
    /// program, and where fetched PDBs are; empty where not known.
    own: struct { exe: []const u8 = "", symbols_dir: []const u8 = "" } = .{},
    /// The processes, threads and modules listed, in `arena`.
    arena: std.heap.ArenaAllocator,

    pub fn init(gpa: Allocator) Link {
        return .{ .gpa = gpa, .arena = .init(gpa) };
    }

    pub fn deinit(self: *Link) void {
        // all asked first, as each is waited for
        for (self.members.items) |m| m.session.disconnect() catch {};
        for (self.members.items) |m| m.session.finish();
        self.members.deinit(self.gpa);
        self.detached.deinit(self.gpa);
        self.arena.deinit();
    }

    pub fn reserve(self: *Link) Allocator.Error!void {
        try self.members.ensureUnusedCapacity(self.gpa, 1);
    }

    /// `s` started, after `reserve`.
    pub fn add(self: *Link, s: *Session) void {
        self.last_number += 1;
        s.setNumber(self.last_number);
        self.members.appendAssumeCapacity(.{ .session = s });
        if (self.session == null) self.session = s;
    }

    /// The session that has `process`.
    pub fn of(self: *const Link, process: Handle) ?*Session {
        const m = self.memberOf(process) orelse return null;
        return m.session;
    }

    fn memberOf(self: *const Link, process: Handle) ?*Member {
        for (self.members.items) |*m| if (m.session.processHandle().eql(process)) return m;
        return null;
    }

    /// Whether `process` was let go.
    pub fn wasDetached(self: *const Link, process: Handle) bool {
        return std.mem.findScalar(u32, self.detached.items, process.index) != null;
    }

    /// Whether a session goes on that has not begun to end.
    pub fn anyLive(self: *const Link) bool {
        for (self.members.items) |m| if (isLive(m.session)) return true;
        return false;
    }

    /// Whether a session has events not yet taken.
    pub fn hasEvents(self: *const Link) bool {
        for (self.members.items) |m| if (m.session.events.items.len != 0) return true;
        return false;
    }
};

pub fn isLive(s: *const Session) bool {
    return s.state != .ending and s.state != .ended;
}

/// The sessions' events since the last call, in `arena`, those that the
/// debugger is to know of applied to it; the sessions that ended freed.
pub fn poll(d: *Debugger, arena: Allocator) Allocator.Error![]const Event {
    const link = &d.dap;
    var out: std.ArrayList(Event) = .empty;
    follow(d);
    for (link.members.items) |*m| {
        for (try m.session.poll(arena)) |ev| {
            if (!try take(link, m, ev)) continue;
            try d.apply(&.{ev});
            try out.append(arena, ev);
        }
    }
    var i: usize = 0;
    while (i < link.members.items.len) {
        const s = link.members.items[i].session;
        if (s.state != .ended) {
            i += 1;
            continue;
        }
        _ = link.members.orderedRemove(i);
        if (link.session == s) link.session = null;
        // the evaluator may have what is the session's
        d.tables.evaluator.invalidate();
        s.finish();
    }
    if (link.members.items.len == 0) {
        link.holding = false;
        return out.items;
    }
    if (link.session == null) link.session = link.members.items[0].session;
    if (link.holding) if (try hold(d)) |ev| {
        try d.apply(&.{ev});
        try out.append(arena, ev);
    };
    return out.items;
}

/// Whether `ev` of the member `m` is the debugger's to know of.
fn take(link: *Link, m: *Member, ev: Event) Allocator.Error!bool {
    switch (ev.kind) {
        .started => return !link.holding,
        .stopped => {
            // of no process: the session's end, and the run's with the last
            if (ev.parent.isZero()) {
                for (link.members.items) |x| if (x.session != m.session and !x.session.finished) return false;
                link.holding = false;
                return true;
            }
            const for_another = m.held and ev.cause == .interrupted_by_halt;
            m.held = false;
            if (link.holding and link.session != m.session) {
                if (ev.cause != .interrupted_by_halt) m.unseen = true;
                return false;
            }
            if (for_another and !link.holding) {
                // the stop it was paused for is over
                try m.session.continueRun();
                return false;
            }
            link.holding = true;
            link.session = m.session;
            m.unseen = false;
            return true;
        },
        else => return true,
    }
}

/// While a stop is shown: those that run are paused, once each, and where
/// the session shown is gone, another that is stopped is shown. Where only
/// ones that do not pause are left, the event that they run.
fn hold(d: *Debugger) Allocator.Error!?Event {
    const link = &d.dap;
    var may_stop = false;
    for (link.members.items) |*m| {
        const s = m.session;
        if (s.state == .running and !m.held) {
            m.held = true;
            try s.pause();
        }
        if (s.state == .stopped or s.state == .starting or s.pausing) may_stop = true;
    }
    if (d.stopped != null) return null;
    for (link.members.items) |*m| {
        if (m.session.state != .stopped or m.session.thread == null) continue;
        if (m.unseen) {
            try show(link, m);
        } else try select(d, m.session);
        return null;
    }
    if (may_stop) return null;
    for (link.members.items) |m| if (m.session.state == .running) {
        link.holding = false;
        return .{ .kind = .started };
    };
    return null;
}

/// The stop of `m` said again, to be shown.
fn show(link: *Link, m: *Member) Allocator.Error!void {
    m.unseen = false;
    link.holding = false;
    try m.session.sayStopped();
}

/// The views follow the stopped thread of `s`; the status stays.
fn select(d: *Debugger, s: *Session) Allocator.Error!void {
    const thread = s.thread orelse return;
    d.dap.session = s;
    d.stopped = .{ .thread = s.threadHandle(thread), .process = s.processHandle(), .vaddr = 0 };
    d.place_pending = true;
    d.place_quiet = true;
    d.stack.reset();
    d.tables.evaluator.invalidate();
}

/// The session is that of the thread selected in the views.
pub fn follow(d: *Debugger) void {
    const st = d.stopped orelse return;
    const m = d.dap.memberOf(st.process) orelse return;
    m.unseen = false;
    if (m.session == d.dap.session) return;
    d.dap.session = m.session;
    d.tables.evaluator.invalidate();
}

pub const Step = struct { kind: Session.Step, by_instruction: bool = false, target: ?i64 = null };

/// All go on, the session's thread by `step` where given; a stop not yet
/// shown is shown in place of it.
pub fn goOn(d: *Debugger, step: ?Step) Allocator.Error!void {
    const link = &d.dap;
    if (link.holding) for (link.members.items) |*m| if (m.unseen and m.session.state == .stopped) return show(link, m);
    const s = link.session orelse return;
    if (step != null and s.state != .stopped) return;
    link.holding = false;
    for (link.members.items) |*m| {
        if (!m.session.pausing) m.held = false;
        if (m.session == s) if (step) |x| {
            if (x.target) |t| try s.stepInTarget(t) else try s.step(x.kind, x.by_instruction);
            continue;
        };
        try m.session.continueRun();
    }
}

/// All are halted; the first that stops is shown.
pub fn halt(d: *Debugger) Allocator.Error!void {
    for (d.dap.members.items) |*m| {
        m.held = false;
        try m.session.pause();
    }
}

/// All are ended; again while they end, the adapters are.
pub fn kill(d: *Debugger) Allocator.Error!void {
    for (d.dap.members.items) |m| try m.session.kill();
}

/// Lets the debuggee of `s` go on by itself, and ends the session.
pub fn detach(link: *Link, s: *Session) Allocator.Error!void {
    try link.detached.append(link.gpa, s.number);
    try s.detach();
}
