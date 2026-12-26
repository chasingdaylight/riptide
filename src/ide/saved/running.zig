//! What runs, handed to the interface's next code (#787): the shells, the
//! processes, the agents' endpoints and the debugger's engine are the
//! host's (#783) and go over as they are, in lists (`Handles`), and the
//! interface's side of each is written as text, with the number it has in
//! its list. Both together make it again. The text is for the running
//! program alone, as it has the endpoints' tokens; what a file keeps is
//! the other parts'.

const std = @import("std");
const vt = @import("rstd").vt;
const acp_form = @import("acp.zig");
const agents_form = @import("agents.zig");
const debugger_form = @import("debugger.zig");
const servers_form = @import("servers.zig");
const session_form = @import("session.zig");
const terminals_form = @import("terminals.zig");
const Endpoint = @import("../agents/Endpoint.zig");
const Engine = @import("../debugger/Engine.zig");
const Frame = @import("../Frame.zig");
const Process = @import("../../project/Process.zig");
const Pty = @import("../terminal/Pty.zig");

const Allocator = std.mem.Allocator;
pub const Error = Allocator.Error || error{
    /// The text names what was not handed over, or not all that was.
    BadSaved,
};

/// A shell and the screen its output is on.
pub const Terminal = struct { pty: ?Pty, screen: *vt.Screen };

/// What is handed over; each is ended by the interface that has it then.
pub const Handles = struct {
    processes: []const *Process = &.{},
    terminals: []const Terminal = &.{},
    endpoints: []const Endpoint = &.{},
    engine: ?Engine = null,
    /// RIPTIDE's program and the folder of the PDBs it fetches, the host's
    /// strings (`dap_group.Link.own`).
    exe: []const u8 = "",
    symbols_dir: []const u8 = "",
    /// The lock on the session's file (#772).
    session_lock: ?std.Io.File = null,
};

/// Lists what is handed over, in `arena`; the numbers are from 1.
pub const Giver = struct {
    arena: Allocator,
    processes: std.ArrayList(*Process) = .empty,
    terminals: std.ArrayList(Terminal) = .empty,
    endpoints: std.ArrayList(Endpoint) = .empty,
    engine: ?Engine = null,
    exe: []const u8 = "",
    symbols_dir: []const u8 = "",
    session_lock: ?std.Io.File = null,

    pub fn process(self: *Giver, p: *Process) Allocator.Error!usize {
        try self.processes.append(self.arena, p);
        return self.processes.items.len;
    }

    pub fn terminal(self: *Giver, t: Terminal) Allocator.Error!usize {
        try self.terminals.append(self.arena, t);
        return self.terminals.items.len;
    }

    /// 0 for none.
    pub fn endpoint(self: *Giver, e: ?Endpoint) Allocator.Error!usize {
        try self.endpoints.append(self.arena, e orelse return 0);
        return self.endpoints.items.len;
    }

    pub fn handles(self: *const Giver) Handles {
        return .{ .processes = self.processes.items, .terminals = self.terminals.items, .endpoints = self.endpoints.items, .engine = self.engine, .exe = self.exe, .symbols_dir = self.symbols_dir, .session_lock = self.session_lock };
    }
};

/// Gives each of what was handed over once, by its number.
pub const Taker = struct {
    io: std.Io,
    handles: *const Handles,
    processes: []bool,
    terminals: []bool,
    endpoints: []bool,
    engine_taken: bool = false,
    lock_taken: bool = false,

    pub fn init(arena: Allocator, io: std.Io, handles: *const Handles) Allocator.Error!Taker {
        const self: Taker = .{
            .io = io,
            .handles = handles,
            .processes = try arena.alloc(bool, handles.processes.len),
            .terminals = try arena.alloc(bool, handles.terminals.len),
            .endpoints = try arena.alloc(bool, handles.endpoints.len),
        };
        for ([_][]bool{ self.processes, self.terminals, self.endpoints }) |l| @memset(l, false);
        return self;
    }

    pub fn process(self: *Taker, number: usize) Error!*Process {
        return self.handles.processes[try once(self.processes, number)];
    }

    pub fn terminal(self: *Taker, number: usize) Error!Terminal {
        return self.handles.terminals[try once(self.terminals, number)];
    }

    /// Null for 0.
    pub fn endpoint(self: *Taker, number: usize) Error!?Endpoint {
        if (number == 0) return null;
        return self.handles.endpoints[try once(self.endpoints, number)];
    }

    pub fn engine(self: *Taker) ?Engine {
        self.engine_taken = true;
        return self.handles.engine;
    }

    pub fn sessionLock(self: *Taker) Error!std.Io.File {
        self.lock_taken = true;
        return self.handles.session_lock orelse error.BadSaved;
    }

    fn once(taken: []bool, number: usize) Error!usize {
        if (number == 0 or number > taken.len or taken[number - 1]) return error.BadSaved;
        taken[number - 1] = true;
        return number - 1;
    }

    /// `error.BadSaved` where something handed over was not taken: nothing
    /// would end it.
    fn finish(self: *const Taker) Error!void {
        for ([_][]const bool{ self.processes, self.terminals, self.endpoints }) |l| {
            if (std.mem.findScalar(bool, l, false) != null) return error.BadSaved;
        }
        if (self.handles.engine != null and !self.engine_taken) return error.BadSaved;
        if (self.handles.session_lock != null and !self.lock_taken) return error.BadSaved;
    }
};

/// The build that runs and the steps' listing, by number; 0 for none.
pub const Project = struct { build: usize = 0, listing: usize = 0 };

terminals: terminals_form.Saved = .{},
servers: servers_form.Saved = .{},
project: Project = .{},
agents: agents_form.Saved = .{},
acp: acp_form.Saved = .{},
debugger: debugger_form.Saved = .{},
session: session_form.Saved = .{},

const Running = @This();

/// What runs in `fr`: its text's data in `giver.arena`, strings the
/// frame's own, and what is handed over in `giver`. Nothing changes.
pub fn take(fr: *const Frame, giver: *Giver) Allocator.Error!Running {
    var out: Running = .{
        .terminals = try .take(giver, &fr.terminals),
        .servers = try .take(giver, &fr.servers),
        .agents = try .take(giver, fr),
        .acp = try .take(giver, &fr.acp),
        .debugger = try .take(giver, &fr.debugger),
        .session = try .take(giver, &fr.session),
    };
    if (fr.projects.current) |*p| {
        if (p.build.process) |x| out.project.build = try giver.process(x);
        if (p.listing) |x| out.project.listing = try giver.process(x);
    }
    return out;
}

/// Gives it to `fr`, a new frame with its project made. Where this fails,
/// `letGo` the frame before it ends, as it may have some.
pub fn put(self: *const Running, arena: Allocator, io: std.Io, handles: *const Handles, fr: *Frame) Error!void {
    var taker: Taker = try .init(arena, io, handles);
    if (self.project.build != 0 or self.project.listing != 0) {
        const p = if (fr.projects.current) |*p| p else return error.BadSaved;
        if (self.project.build != 0) p.build.process = try taker.process(self.project.build);
        if (self.project.listing != 0) p.listing = try taker.process(self.project.listing);
    }
    try self.terminals.put(&taker, &fr.terminals);
    try self.servers.put(&taker, &fr.servers);
    try self.agents.put(&taker, fr);
    try self.acp.put(&taker, &fr.acp);
    try self.debugger.put(&taker, &fr.debugger);
    try self.session.put(&taker, &fr.session);
    try taker.finish();
}

/// Has `fr` forget what runs without ending it, as another frame has it.
pub fn letGo(fr: *Frame) void {
    if (fr.projects.current) |*p| {
        p.build.process = null;
        p.listing = null;
    }
    fr.terminals.letGo();
    fr.servers.letGo();
    fr.mcp.endpoint = null;
    fr.claude_ide.letGo();
    fr.acp.letGo();
    fr.debugger.engine = null;
    fr.session.letGo();
}
