//! A converter process: `riptide rdi` started without a console window,
//! put in the cache's job before it runs, and waited for. The
//! `process_launch` and `process_join` of `di_async_tick` (`src/dbg_info/
//! dbg_info.c`) of the RAD Debugger at d33d0a49 (MIT; Epic Games Tools).

const std = @import("std");
const rstd = @import("rstd");

const Io = std.Io;
const Atomic = std.atomic.Value;
const job = rstd.windows.job;
const kernel32 = rstd.win32.kernel32;

/// How a conversion ended.
pub const Outcome = enum { done, failed, not_started, canceled };

/// Runs `argv` to its end, in `job` (a job object's `HANDLE`) when there is
/// one; ends it early when `cancel` turns true.
pub fn run(io: Io, argv: []const []const u8, job_handle: ?*anyopaque, cancel: *const Atomic(bool)) Outcome {
    var child = std.process.spawn(io, .{
        .argv = argv,
        .stdin = .ignore,
        .stdout = .ignore,
        .stderr = .ignore,
        .create_no_window = true,
        .start_suspended = true,
    }) catch return .not_started;
    const process = child.id orelse return .not_started;
    if (job_handle) |h| {
        const j: job.Job = .{ .handle = @ptrCast(h) };
        j.assign(process) catch {
            child.kill(io);
            return .not_started;
        };
    }
    job.resumeThread(child.thread_handle);
    while (kernel32.WaitForSingleObject(process, 100) == .WAIT_TIMEOUT) {
        if (cancel.load(.acquire)) {
            child.kill(io);
            return .canceled;
        }
    }
    const term = child.wait(io) catch {
        child.kill(io);
        return .failed;
    };
    return if (term.success()) .done else .failed;
}
