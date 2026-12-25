//! The debugger's engine as the window starts it (#250): its
//! converters in a job that ends them when it is closed, `riptide rdi` as
//! its converter, PDBs fetched into RIPTIDE's `symbols` folder as the
//! user's settings say, and frames asked for from its threads.

const std = @import("std");
const rstd = @import("rstd");
const ide = @import("../ide/__root__.zig");

const Allocator = std.mem.Allocator;
const Job = rstd.windows.job.Job;

/// Starts the engine of `fr` with its RDIs in `rdis_dir`, the converter's
/// path in `arena`, which outlives it; the status bar says why it is not
/// there if it cannot be. The job `job` must stay open until the frame has
/// let the engine go.
pub fn start(gpa: Allocator, arena: Allocator, io: std.Io, fr: *ide.Frame, job: ?Job, rdis_dir: ?[]const u8, wake: *const fn (?*anyopaque) void) Allocator.Error!void {
    const j = job orelse return fr.setStatus("The debugger is not there: no job could be made for its converters");
    const dir = rdis_dir orelse return fr.setStatus("The debugger is not there: LOCALAPPDATA is not set");
    const exe = std.process.executablePathAlloc(io, arena) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return fr.setStatus("The debugger is not there: the program's path is not known"),
    };
    const converter = try arena.dupe([]const u8, &.{ exe, "rdi" });
    // beside the RDIs, in RIPTIDE's local folder
    const symbols_dir = try std.Io.Dir.path.join(arena, &.{ std.Io.Dir.path.dirname(dir) orelse dir, "symbols" });
    fr.debugger.dap.own = .{ .exe = exe, .symbols_dir = symbols_dir };
    fr.debugger.engine = ide.debugger.Engine.start(gpa, io, .{
        .converter = converter,
        .rdis_dir = dir,
        .symbols_dir = symbols_dir,
        .symbols = fr.symbols.value,
        .job = j.handle,
        .wake = wake,
    }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return fr.setStatus("The debugger is not there: its threads could not be started"),
    };
}
