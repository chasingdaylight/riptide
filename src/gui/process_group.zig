//! The window's way of starting a process whose output and error output are
//! one pipe (`rstd.windows.process`), and of ending a process with those it
//! started: a job object (`rstd.windows.job`) per process, which ends them
//! all when it is ended or closed, so that stopping `zig build` also ends
//! its build runner and compilers.

const std = @import("std");
const rstd = @import("rstd");
const project = @import("../project/__root__.zig");

const job = rstd.windows.job;
const HANDLE = std.os.windows.HANDLE;

pub const group: project.Process.Group = .{ .spawn = spawn, .adopt = adopt, .kill = kill, .release = release };

fn spawn(_: ?*anyopaque, gpa: std.mem.Allocator, io: std.Io, options: std.process.SpawnOptions) std.process.SpawnError!std.process.Child {
    return rstd.windows.process.spawnTogether(gpa, io, options);
}

/// Puts the process, started suspended, in a job of its own and lets it go
/// on; without a job it goes on alone.
fn adopt(_: ?*anyopaque, child: *std.process.Child) ?*anyopaque {
    defer job.resumeThread(child.thread_handle);
    const process = child.id orelse return null;
    const j = job.Job.create() catch return null;
    j.assign(process) catch {
        j.close();
        return null;
    };
    return j.handle;
}

fn kill(_: ?*anyopaque, handle: *anyopaque) void {
    const j: job.Job = .{ .handle = @ptrCast(handle) };
    j.terminate(1);
}

fn release(_: ?*anyopaque, handle: *anyopaque) void {
    const j: job.Job = .{ .handle = @ptrCast(handle) };
    j.close();
}

test {
    _ = @import("_test/process_group.zig");
}
