//! What fetches a package's file for the window: an HTTPS GET through
//! WinHTTP (`rstd.windows.http`), the job's progress kept as it comes.

const std = @import("std");
const http = @import("rstd").windows.http;
const Job = @import("../packages/Job.zig");

const Allocator = std.mem.Allocator;

pub const fetcher: Job.Fetcher = .{ .get = get };

fn get(_: ?*anyopaque, gpa: Allocator, url: []const u8, out: *std.Io.Writer, limit: u64, job: *Job) Job.FetchError!void {
    http.get(gpa, url, out, .{
        .limit = limit,
        .cancel = &job.cancel,
        .progress = .{ .ctx = job, .func = progress },
        .user_agent = "RIPTIDE",
    }, null) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.TooLarge => error.TooLarge,
        error.Canceled => error.Canceled,
        error.WriteFailed => error.WriteFailed,
        error.BadUrl, error.RequestFailed, error.BadStatus => error.Failed,
    };
}

fn progress(ctx: ?*anyopaque, received: u64, total: ?u64) void {
    const job: *Job = @ptrCast(@alignCast(ctx));
    job.received.store(received, .release);
    if (total) |t| job.expected.store(t, .release);
}
