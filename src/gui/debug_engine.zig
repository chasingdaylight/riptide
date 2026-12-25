//! The debugger's engine as the window starts it (#250): its
//! converters in a job that ends them when it is closed, `riptide rdi` as
//! its converter, PDBs fetched into RIPTIDE's `symbols` folder as the
//! user's settings say, and frames asked for from its threads.

const std = @import("std");
const rstd = @import("rstd");
const Engine = @import("../ide/debugger/Engine.zig");
const line = @import("table.zig");
const SymbolSettings = @import("../debug/info/symbols.zig").Settings;

const Allocator = std.mem.Allocator;
const Job = rstd.windows.job.Job;

/// Starts the engine into `made` with its RDIs in `rdis_dir`, the paths in
/// `arena`, which outlives it; the result says why it is not there if it
/// cannot be. The job `job` must stay open until the engine is stopped.
pub fn start(gpa: Allocator, arena: Allocator, io: std.Io, job: ?Job, rdis_dir: ?[]const u8, symbols: SymbolSettings, wake: *const fn (?*anyopaque) void, made: *line.Debugger) line.EngineResult {
    const j = job orelse return .no_job;
    const dir = rdis_dir orelse return .no_folder;
    const exe = std.process.executablePathAlloc(io, arena) catch |err| return switch (err) {
        error.OutOfMemory => .out_of_memory,
        else => .no_path,
    };
    const converter = arena.dupe([]const u8, &.{ exe, "rdi" }) catch return .out_of_memory;
    // beside the RDIs, in RIPTIDE's local folder
    const symbols_dir = std.Io.Dir.path.join(arena, &.{ std.Io.Dir.path.dirname(dir) orelse dir, "symbols" }) catch return .out_of_memory;
    made.exe = exe;
    made.symbols_dir = symbols_dir;
    made.engine = Engine.start(gpa, io, .{
        .converter = converter,
        .rdis_dir = dir,
        .symbols_dir = symbols_dir,
        .symbols = symbols,
        .job = j.handle,
        .wake = wake,
    }) catch |err| return switch (err) {
        error.OutOfMemory => .out_of_memory,
        else => .no_threads,
    };
    return .ok;
}
