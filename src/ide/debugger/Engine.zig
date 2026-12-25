//! The debugger's engine as the window runs it: the debug-info cache and
//! the control thread, started with the window and ended with it, which
//! kills what it still debugs and lets go what it was attached to (design,
//! "Threads").

const std = @import("std");
const debug = @import("../../debug/__root__.zig");
const path_maps = @import("../../project/path_maps.zig");

const Allocator = std.mem.Allocator;
const Ctrl = debug.engine.Ctrl;
const DebugInfo = debug.info.DebugInfo;

const Engine = @This();

pub const Options = struct {
    /// `riptide rdi`'s command line before its arguments.
    converter: []const []const u8,
    /// Where an RDI goes when the folder of its PDB cannot be written.
    rdis_dir: []const u8,
    /// Where PDBs fetched from symbol servers go; none fetched when empty.
    symbols_dir: []const u8 = "",
    /// The user's symbol path and whether it downloads.
    symbols: debug.info.symbols.Settings = .{},
    /// A job object (a `HANDLE`) that ends what it holds when closed: the
    /// converters go in it.
    job: ?*anyopaque = null,
    /// One that the job each debuggee has of its own nests in: the tests'
    /// watchdogs' alone, since closing it ends what was detached from too.
    launch_job: ?*anyopaque = null,
    /// Asks the window for a frame, from the engine's threads.
    wake: ?*const fn (ctx: ?*anyopaque) void = null,
    wake_ctx: ?*anyopaque = null,
    debug_info_wait_us: u64 = 60 * std.time.us_per_s,
};

di: *DebugInfo,
ctrl: *Ctrl,
launch_job: ?*anyopaque,
/// The user's and the project's, for the files debug info names; the
/// window's thread's.
maps: path_maps.Kept,

pub const StartError = DebugInfo.InitError || Ctrl.InitError;

pub fn start(gpa: Allocator, io: std.Io, opts: Options) StartError!Engine {
    const di = try DebugInfo.init(gpa, io, .{
        .converter = opts.converter,
        .rdis_dir = opts.rdis_dir,
        .symbols_dir = opts.symbols_dir,
        .job = opts.job,
        .wake = opts.wake,
        .wake_ctx = opts.wake_ctx,
    });
    errdefer di.deinit();
    if (di.symbols) |*s| try s.set(opts.symbols);
    const ctrl = try Ctrl.init(gpa, io, di, .{
        .debug_info_wait_us = opts.debug_info_wait_us,
        .wakeup_hook = opts.wake,
        .wakeup_ctx = opts.wake_ctx,
    });
    return .{ .di = di, .ctrl = ctrl, .launch_job = opts.launch_job, .maps = .{ .arena = .init(gpa) } };
}

/// Lets go the debuggees attached to, kills the others, waits for that, and
/// ends the threads.
pub fn stop(self: *Engine) void {
    self.ctrl.deinit();
    self.di.deinit();
    self.maps.deinit();
}
