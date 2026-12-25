//! The window's side of what lasts through a reload of the interface
//! (#783): the threads of processes, terminals, the agents' endpoints and
//! the debugger's engine are started here, so that they run the window's
//! code with the window's `Io`, whatever becomes of the interface's.

const std = @import("std");
const rstd = @import("rstd");
const agent_pipe = @import("agent_pipe.zig");
const agent_socket = @import("agent_socket.zig");
const debug_engine = @import("debug_engine.zig");
const line = @import("table.zig");
const process_group = @import("process_group.zig");
const shell_pty = @import("../ide/terminal/shell_pty.zig");
const Process = @import("../project/Process.zig");
const SymbolSettings = @import("../debug/info/symbols.zig").Settings;

const Allocator = std.mem.Allocator;
const Job = rstd.windows.job.Job;

const Lasting = @This();

gpa: Allocator,
io: std.Io,
/// The engine's paths.
arena: std.heap.ArenaAllocator,
rdis_dir: ?[]const u8,
wake: *const fn (?*anyopaque) void,
/// What the debugger's converters run in.
debug_job: ?Job,
pty_base: shell_pty.Base,
pipe_base: agent_pipe.Base,
socket_base: agent_socket.Base,

/// The terminals' shells start with the variables of `environ`; the
/// debugger keeps its RDIs in `rdis_dir`, and is not there without it, and
/// its threads ask for frames with `wake`.
pub fn init(gpa: Allocator, io: std.Io, environ: *const std.process.Environ.Map, rdis_dir: ?[]const u8, wake: *const fn (?*anyopaque) void) Lasting {
    return .{
        .gpa = gpa,
        .io = io,
        .arena = .init(gpa),
        .rdis_dir = rdis_dir,
        .wake = wake,
        .debug_job = Job.create() catch null,
        .pty_base = .{ .io = io, .environ = environ },
        .pipe_base = .{ .io = io },
        .socket_base = .{ .io = io },
    };
}

/// Once everything started here has ended.
pub fn deinit(self: *Lasting) void {
    if (self.debug_job) |j| j.close();
    self.arena.deinit();
}

/// Points to `self`, which must stay where it is.
pub fn starters(self: *Lasting) line.Starters {
    return .{
        .process = .{ .ctx = self, .begin = beginProcess },
        .terminal = shell_pty.starter(&self.pty_base),
        .agent_pipe = agent_pipe.starter(&self.pipe_base),
        .agent_socket = agent_socket.starter(&self.socket_base),
        .ctx = self,
        .engine = startEngine,
    };
}

fn beginProcess(ctx: ?*anyopaque, process: *Process) bool {
    const self: *const Lasting = @ptrCast(@alignCast(ctx orelse return false));
    process.io = self.io;
    process.group = process_group.group;
    process.begin() catch return false;
    return true;
}

fn startEngine(ctx: *anyopaque, symbols: *const SymbolSettings, made: *line.Debugger) callconv(.c) line.EngineResult {
    const self: *Lasting = @ptrCast(@alignCast(ctx));
    return debug_engine.start(self.gpa, self.arena.allocator(), self.io, self.debug_job, self.rdis_dir, symbols.*, self.wake, made);
}
