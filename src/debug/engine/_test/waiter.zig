//! A program started without a debugger (`waiter.c`), without a window in
//! a job, for the tests of Attach and Detach.

const std = @import("std");
const rstd = @import("rstd");
const build_options = @import("build_options");

const job_mod = rstd.windows.job;
const kernel32 = rstd.win32.kernel32;
const threading = rstd.win32.system.threading;
const HANDLE = rstd.win32.foundation.HANDLE;

pub const exe = build_options.waiter_exe;
pub const src = build_options.waiter_src;

pub const Waiter = struct {
    pid: u32,
    handle: HANDLE,
    event: HANDLE,

    /// Starts it in `job`, and waits until it runs.
    pub fn start(gpa: std.mem.Allocator, job: job_mod.Job) !Waiter {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const a = arena.allocator();
        const cmd = try std.unicode.utf8ToUtf16LeAllocZ(a, try a.print("\"{s}\"", .{exe}));
        var startup = std.mem.zeroes(threading.STARTUPINFOW);
        startup.cb = @sizeOf(threading.STARTUPINFOW);
        var info = std.mem.zeroes(threading.PROCESS_INFORMATION);
        if (kernel32.CreateProcessW(null, cmd.ptr, null, null, 0, .{ .CREATE_NO_WINDOW = 1, .CREATE_SUSPENDED = 1 }, null, null, &startup, &info) == 0) return error.CannotStart;
        const h = info.hProcess orelse return error.CannotStart;
        const thread = info.hThread orelse return error.CannotStart;
        defer _ = kernel32.CloseHandle(thread);
        errdefer _ = kernel32.CloseHandle(h);
        job.assign(h) catch |err| {
            _ = kernel32.TerminateProcess(h, 1);
            return err;
        };
        job_mod.resumeThread(thread);
        const name = try a.printSentinel("riptide-waiter-{d}", .{info.dwProcessId}, 0);
        for (0..1000) |_| {
            if (kernel32.OpenEventA(.{ .EVENT_MODIFY_STATE = 1 }, 0, name.ptr)) |e| return .{ .pid = info.dwProcessId, .handle = h, .event = e };
            kernel32.Sleep(10);
        }
        return error.NoEvent;
    }

    /// The one that runs already as the process `pid`.
    pub fn open(pid: u32) !Waiter {
        const h = kernel32.OpenProcess(.{ .SYNCHRONIZE = 1, .QUERY_LIMITED_INFORMATION = 1 }, 0, pid) orelse return error.NoProcess;
        errdefer _ = kernel32.CloseHandle(h);
        var buf: [64]u8 = undefined;
        const name = try std.mem.printSentinel(&buf, "riptide-waiter-{d}", .{pid}, 0);
        const e = kernel32.OpenEventA(.{ .EVENT_MODIFY_STATE = 1 }, 0, name.ptr) orelse return error.NoEvent;
        return .{ .pid = pid, .handle = h, .event = e };
    }

    pub fn deinit(w: Waiter) void {
        _ = kernel32.CloseHandle(w.event);
        _ = kernel32.CloseHandle(w.handle);
    }

    /// Whether it ends within `ms`.
    pub fn ended(w: Waiter, ms: u32) bool {
        return kernel32.WaitForSingleObject(w.handle, ms) == .NO_ERROR;
    }

    /// The exit code once told to end: 21 where it still runs as it should.
    pub fn end(w: Waiter) !u32 {
        _ = kernel32.SetEvent(w.event);
        if (kernel32.WaitForSingleObject(w.handle, 10_000) != .NO_ERROR) return error.StillRuns;
        var code: u32 = 0;
        _ = kernel32.GetExitCodeProcess(w.handle, &code);
        return code;
    }
};
