//! The jobs of the programs the engine launched, one each, which end them
//! when the engine ends or RIPTIDE does, however it does (#612). Not the
//! reference's. A program let go by Detach leaves its job's hold, with the
//! programs it started.

const std = @import("std");
const rstd = @import("rstd");

const Allocator = std.mem.Allocator;
const Job = rstd.windows.job.Job;

const LaunchJobs = @This();

const Launched = struct { pid: u64, job: Job };

list: std.ArrayList(Launched) = .empty,

/// Ends what is still held.
pub fn deinit(self: *LaunchJobs, gpa: Allocator) void {
    for (self.list.items) |l| l.job.close();
    self.list.deinit(gpa);
}

/// Room for one more `add`.
pub fn reserve(self: *LaunchJobs, gpa: Allocator) Allocator.Error!void {
    try self.list.ensureUnusedCapacity(gpa, 1);
}

/// Holds `job`, which has the process `pid`, after `reserve`.
pub fn add(self: *LaunchJobs, pid: u64, job: Job) void {
    self.list.appendAssumeCapacity(.{ .pid = pid, .job = job });
}

/// Lets the process `pid` outlive the engine; nothing where it was not
/// launched. On an error it is still held.
pub fn letGo(self: *LaunchJobs, pid: u64) error{CannotLetGo}!void {
    // from the newest: Windows may give an ID again
    var i = self.list.items.len;
    while (i > 0) {
        i -= 1;
        const l = self.list.items[i];
        if (l.pid != pid) continue;
        try l.job.letGo();
        l.job.close();
        _ = self.list.orderedRemove(i);
        return;
    }
}
