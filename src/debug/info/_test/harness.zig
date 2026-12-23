//! What the debug-info cache's tests share: a cache whose converter is the
//! one `zig build test` builds (`debug/_test/converter.zig`), started
//! without a window in a job that a watchdog ends after `deadline_ms` and
//! that ends it when closed.
// cspell:ignore rdis voff

const std = @import("std");
const rstd = @import("rstd");
const bins = @import("rstd_test_bins");
const build_options = @import("build_options");
const info = @import("../__root__.zig");

const testing = std.testing;
const Io = std.Io;
const DebugInfo = info.DebugInfo;
const Key = info.Key;
const artifact = rstd.artifact;
const job = rstd.windows.job;
const kernel32 = rstd.win32.kernel32;

/// How long a test may wait for its conversions.
pub const deadline_ms = 60_000;

pub const Harness = struct {
    arena_state: std.heap.ArenaAllocator,
    tmp: testing.TmpDir,
    dir: []const u8,
    job: job.Job,
    stop: rstd.win32.foundation.HANDLE,
    watchdog: std.Thread,
    timed_out: std.atomic.Value(bool) = .init(false),
    di: *DebugInfo,

    pub fn init(h: *Harness) !void {
        h.arena_state = .init(testing.allocator);
        errdefer h.arena_state.deinit();
        h.tmp = testing.tmpDir(.{});
        errdefer h.tmp.cleanup();
        h.dir = try h.arena().print(".zig-cache/tmp/{s}", .{h.tmp.sub_path});
        h.job = try .create();
        errdefer h.job.close();
        h.stop = kernel32.CreateEventW(null, 1, 0, null) orelse return error.NoEvent;
        errdefer _ = kernel32.CloseHandle(h.stop);
        h.timed_out = .init(false);
        h.watchdog = try std.Thread.spawn(.{}, watch, .{h});
        errdefer h.endWatchdog();
        h.di = try h.newCache("");
    }

    /// A cache of its own, fetching into `symbols_dir` where it is not empty.
    pub fn newCache(h: *Harness, symbols_dir: []const u8) !*DebugInfo {
        return DebugInfo.init(testing.allocator, testing.io, .{
            .converter = &.{build_options.converter_exe},
            .rdis_dir = try h.path("rdis"),
            .symbols_dir = symbols_dir,
            .job = h.job.handle,
            .cpu_count = 4,
        });
    }

    fn watch(h: *Harness) void {
        if (kernel32.WaitForSingleObject(h.stop, deadline_ms) == .WAIT_TIMEOUT) {
            h.timed_out.store(true, .release);
            h.job.terminate(0xdead);
        }
    }

    fn endWatchdog(h: *Harness) void {
        _ = kernel32.SetEvent(h.stop);
        h.watchdog.join();
    }

    pub fn deinit(h: *Harness) void {
        h.di.deinit();
        h.endWatchdog();
        h.job.terminate(1);
        h.job.close();
        _ = kernel32.CloseHandle(h.stop);
        h.tmp.cleanup();
        h.arena_state.deinit();
    }

    pub fn arena(h: *Harness) std.mem.Allocator {
        return h.arena_state.allocator();
    }

    pub fn path(h: *Harness, name: []const u8) ![]const u8 {
        return Io.Dir.path.join(h.arena(), &.{ h.dir, name });
    }

    /// The C program's PDB written as `name`; its path and time stamp.
    pub fn writePdb(h: *Harness, name: []const u8) !struct { path: []const u8, timestamp: u64 } {
        try h.tmp.dir.writeFile(testing.io, .{ .sub_path = name, .data = bins.prog_c_pdb });
        const p = try h.path(name);
        return .{ .path = p, .timestamp = try mtime(p) };
    }

    /// The RDI of `key`, waited for until the deadline.
    pub fn load(h: *Harness, access: *artifact.Access, key: Key) !*const rstd.rdi.Parsed {
        const got = try h.di.rdiFromKey(access, key, true, h.di.nowUs() + deadline_ms * 1000);
        if (h.timed_out.load(.acquire)) std.debug.print("info test: the watchdog ended the conversion after {d} ms\n", .{deadline_ms});
        return got orelse error.NotLoaded;
    }

    /// How many events of `kind` came since the last call.
    pub fn count(h: *Harness, events: []const info.Event, kind: info.EventKind) usize {
        _ = h;
        var n: usize = 0;
        for (events) |e| {
            if (e.kind == kind) n += 1;
        }
        return n;
    }
};

pub fn mtime(path: []const u8) !u64 {
    const st = try Io.Dir.cwd().statFile(testing.io, path, .{});
    return info.timestampOf(st.mtime);
}

pub fn expectMain(p: *const rstd.rdi.Parsed) !void {
    const main = p.procedureFromName("main");
    try testing.expect(p.firstVoffFromProcedure(main) != 0);
}
