//! The jobs of the programs the engine launched, one or more each, which
//! end them when the engine ends or RIPTIDE does, however it does (#612).
//! Not the reference's. A program let go by Detach leaves their hold, with
//! the programs it started, one that a launched program started too (#628).

const std = @import("std");
const rstd = @import("rstd");

const Allocator = std.mem.Allocator;
const Job = rstd.windows.job.Job;
const kernel32 = rstd.win32.kernel32;

const LaunchJobs = @This();

/// `pid` is the launched program's, whose jobs have one `launch`.
const Launched = struct { launch: u32, pid: u64, job: Job };

list: std.ArrayList(Launched) = .empty,
launches: u32 = 0,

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
    self.launches += 1;
    self.list.appendAssumeCapacity(.{ .launch = self.launches, .pid = pid, .job = job });
}

/// Lets the process `pid`, launched or started by one that was, outlive
/// the engine; nothing where it is in none of the jobs. On an error it is
/// still held.
pub fn letGo(self: *LaunchJobs, gpa: Allocator, pid: u64) (Allocator.Error || error{CannotLetGo})!void {
    const id: u32 = @intCast(pid);
    const process = kernel32.OpenProcess(.{ .QUERY_LIMITED_INFORMATION = 1 }, 0, id) orelse return;
    defer _ = kernel32.CloseHandle(process);
    for (self.list.items, 0..) |l, i| {
        if (!l.job.has(process)) continue;
        if (l.pid == pid) return self.letGoLaunch(l.launch);
        const held = try l.job.splitOff(gpa, id);
        defer gpa.free(held);
        l.job.close();
        _ = self.list.orderedRemove(i);
        for (held) |job| {
            // one not listed holds its processes until RIPTIDE ends
            self.list.append(gpa, .{ .launch = l.launch, .pid = l.pid, .job = job }) catch {};
        }
        return;
    }
}

fn letGoLaunch(self: *LaunchJobs, launch: u32) error{CannotLetGo}!void {
    var i = self.list.items.len;
    while (i > 0) {
        i -= 1;
        const l = self.list.items[i];
        if (l.launch != launch) continue;
        try l.job.letGo();
        l.job.close();
        _ = self.list.orderedRemove(i);
    }
}
