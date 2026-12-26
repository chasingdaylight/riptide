//! What the engine's tests share: the programs `zig build test` builds
//! for them (`debuggee.c`, `debuggee.zig`), each started without a window
//! in a job that a watchdog ends after `deadline_ms` and that ends it when
//! closed, and the engine that debugs them.

const std = @import("std");
const rstd = @import("rstd");
const build_options = @import("build_options");
const engine = @import("../__root__.zig");
const info = @import("../../info/__root__.zig");

const testing = std.testing;
const Io = std.Io;
const artifact = rstd.artifact;
const rdi = rstd.rdi;
const job = rstd.windows.job;
const kernel32 = rstd.win32.kernel32;
const Ctrl = engine.Ctrl;
const Event = engine.Event;
const Msg = engine.Msg;

/// How long a test may run before the watchdog ends its programs.
pub const deadline_ms = 60_000;

pub const Program = struct { exe: []const u8, src: []const u8 };
pub const c_program: Program = .{ .exe = build_options.debuggee_c_exe, .src = build_options.debuggee_c_src };
pub const zig_program: Program = .{ .exe = build_options.debuggee_zig_exe, .src = build_options.debuggee_zig_src };
/// The C program of 32 bits.
pub const x86_program: Program = .{ .exe = build_options.debuggee_x86_exe, .src = build_options.debuggee_x86_src };
/// The same programs with DWARF in the image; the PDB beside each has the
/// C runtime and what Zig adds, and nothing of the program.
pub const x86_dwarf_program: Program = .{ .exe = build_options.debuggee_x86_dwarf_exe, .src = build_options.debuggee_x86_dwarf_src };
/// Of 32 bits, optimized and without frame pointers, with a PDB and with DWARF.
pub const frames_program: Program = .{ .exe = build_options.frames_exe, .src = build_options.frames_src };
pub const frames_dwarf_program: Program = .{ .exe = build_options.frames_dwarf_exe, .src = build_options.frames_dwarf_src };
/// Optimized, with records in parts.
pub const parts_program: Program = .{ .exe = build_options.parts_exe, .src = build_options.parts_src };
pub const parts_dwarf_program: Program = .{ .exe = build_options.parts_dwarf_exe, .src = build_options.parts_dwarf_src };
pub const parts_x86_program: Program = .{ .exe = build_options.parts_x86_exe, .src = build_options.parts_x86_src };
pub const parts_x86_dwarf_program: Program = .{ .exe = build_options.parts_x86_dwarf_exe, .src = build_options.parts_x86_dwarf_src };
pub const dwarf4_program: Program = .{ .exe = build_options.debuggee_dwarf4_exe, .src = build_options.debuggee_dwarf4_src };
pub const dwarf5_program: Program = .{ .exe = build_options.debuggee_dwarf5_exe, .src = build_options.debuggee_dwarf5_src };
pub const zig_dwarf_program: Program = .{ .exe = build_options.debuggee_zig_dwarf_exe, .src = build_options.debuggee_zig_dwarf_src };
/// Optimized, with a PDB alone and with DWARF.
pub const entry_pdb_program: Program = .{ .exe = build_options.entry_pdb_exe, .src = build_options.entry_pdb_src };
pub const entry_dwarf_program: Program = .{ .exe = build_options.entry_dwarf_exe, .src = build_options.entry_dwarf_src };
/// A loop of ten, for conditions and data breakpoints.
pub const conditions_program: Program = .{ .exe = build_options.conditions_exe, .src = build_options.conditions_src };
pub const conditions_dwarf_program: Program = .{ .exe = build_options.conditions_dwarf_exe, .src = build_options.conditions_dwarf_src };
/// Prints the variables its arguments name.
pub const environment_program: Program = .{ .exe = build_options.environment_exe, .src = build_options.environment_src };

pub const Harness = struct {
    arena_state: std.heap.ArenaAllocator,
    tmp: testing.TmpDir,
    job: job.Job,
    stop: rstd.win32.foundation.HANDLE,
    watchdog: std.Thread,
    timed_out: std.atomic.Value(bool) = .init(false),
    di: *info.DebugInfo,
    ctrl: *Ctrl,
    next_msg_id: engine.MsgId = 1,
    seen: std.ArrayList(Event) = .empty,

    pub fn init(h: *Harness) !void {
        return h.initWith(null);
    }

    /// With `symbols`, the debug-info cache fetches into a folder of the
    /// test's own from the servers it names, without a proxy.
    pub fn initWith(h: *Harness, symbols: ?info.symbols.Settings) !void {
        h.arena_state = .init(testing.allocator);
        errdefer h.arena_state.deinit();
        h.tmp = testing.tmpDir(.{});
        errdefer h.tmp.cleanup();
        h.job = try .create();
        errdefer h.job.close();
        h.stop = kernel32.CreateEventW(null, 1, 0, null) orelse return error.NoEvent;
        errdefer _ = kernel32.CloseHandle(h.stop);
        h.timed_out = .init(false);
        h.seen = .empty;
        h.next_msg_id = 1;
        h.watchdog = try std.Thread.spawn(.{}, watch, .{h});
        errdefer h.endWatchdog();
        h.di = try info.DebugInfo.init(testing.allocator, testing.io, .{
            .converter = &.{build_options.converter_exe},
            .rdis_dir = try h.arena().print(".zig-cache/tmp/{s}/rdis", .{h.tmp.sub_path}),
            .symbols_dir = if (symbols != null) try h.arena().print(".zig-cache/tmp/{s}/symbols", .{h.tmp.sub_path}) else "",
            .job = h.job.handle,
            .cpu_count = 4,
        });
        errdefer h.di.deinit();
        if (h.di.symbols) |*s| {
            s.proxy = .none;
            if (symbols) |settings| try s.set(settings);
        }
        h.ctrl = try Ctrl.init(testing.allocator, testing.io, h.di, .{ .debug_info_wait_us = deadline_ms * 1000 });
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

    /// Ends the programs, then the control thread, which takes their last
    /// events.
    pub fn deinit(h: *Harness) void {
        h.job.terminate(1);
        h.ctrl.deinit();
        h.deinitRest();
    }

    /// `deinit`'s rest, where the control thread has ended.
    pub fn deinitRest(h: *Harness) void {
        h.endWatchdog();
        h.job.close();
        _ = kernel32.CloseHandle(h.stop);
        h.di.deinit();
        h.tmp.cleanup();
        h.arena_state.deinit();
    }

    pub fn arena(h: *Harness) std.mem.Allocator {
        return h.arena_state.allocator();
    }

    /// `p` made absolute, as an editor names a breakpoint's file.
    pub fn absolute(h: *Harness, p: []const u8) ![]const u8 {
        return Io.Dir.cwd().realPathFileAlloc(testing.io, p, h.arena());
    }

    pub fn push(h: *Harness, m: Msg) !engine.MsgId {
        var copy = m;
        copy.msg_id = h.next_msg_id;
        h.next_msg_id += 1;
        try h.ctrl.pushMsgs(&.{copy});
        return copy.msg_id;
    }

    pub fn launch(h: *Harness, p: Program) !void {
        _ = try h.push(.{ .kind = .launch, .cmd_line = &.{p.exe}, .no_window = true, .job = h.job.handle });
    }

    /// The events until the `stopped` of message `id`, which it returns;
    /// the others go to `seen`.
    pub fn waitStopped(h: *Harness, id: engine.MsgId) !Event {
        return h.waitKind(id, .stopped);
    }

    /// `waitStopped` for an event of `kind`.
    pub fn waitKind(h: *Harness, id: engine.MsgId, kind: engine.EventKind) !Event {
        const end = h.di.nowUs() + deadline_ms * 1000;
        while (true) {
            const now = h.di.nowUs();
            if (now >= end) {
                std.debug.print("engine test: no event {t} for message {d} in {d} ms\n", .{ kind, id, deadline_ms });
                return error.Timeout;
            }
            const evs = try h.ctrl.waitEvents(h.arena(), (end - now) * 1000);
            // those after the stop too
            try h.seen.appendSlice(h.arena(), evs);
            for (evs) |e| {
                if (e.kind == kind and e.msg_id == id) {
                    if (h.timed_out.load(.acquire)) std.debug.print("engine test: the watchdog ended the programs after {d} ms\n", .{deadline_ms});
                    // the event comes before the batch ends; registers read sooner may be refused
                    if (!h.ctrl.waitIdle(deadline_ms * std.time.ns_per_ms)) return error.Timeout;
                    return e;
                }
            }
        }
    }

    pub fn run(h: *Harness, bps: []const engine.Breakpoint) !Event {
        return h.waitStopped(try h.push(.{ .kind = .run, .user_bps = bps }));
    }

    /// `d_tick`'s step commands for `thread` of `process`: its trap net
    /// made again while its read is not good, up to 100 times, then a run
    /// with the net and `bps`, or a single step where it has no traps.
    pub fn step(h: *Harness, kind: engine.trap_net.Kind, thread: engine.Handle, process: engine.Handle, bps: []const engine.Breakpoint) !Event {
        var tries: usize = 0;
        const net = while (true) : (tries += 1) {
            const n = try engine.trap_net.fromThread(h.ctrl, h.arena(), kind, thread, &.{});
            if (n.good_read or !n.good_line_info) break n;
            if (tries >= 100) return error.CouldNotStep;
        };
        const msg_kind: engine.MsgKind = if (net.traps.len == 0) .single_step else .run;
        return h.waitStopped(try h.push(.{ .kind = msg_kind, .entity = thread, .parent = process, .traps = net.traps, .user_bps = bps }));
    }

    pub fn countSeen(h: *Harness, kind: engine.EventKind) usize {
        var n: usize = 0;
        for (h.seen.items) |e| {
            if (e.kind == kind) n += 1;
        }
        return n;
    }

    /// The exit code of the `end_proc` seen, if one was.
    pub fn exitCode(h: *Harness) ?u64 {
        for (h.seen.items) |e| {
            if (e.kind == .end_proc) return e.u64_code;
        }
        return null;
    }

    /// The RDI of the module that holds `vaddr` in `process`, alive until
    /// `access` closes, and that module's base.
    pub fn rdiAt(h: *Harness, access: *artifact.Access, process: engine.Handle, vaddr: u64) !struct { r: *const rdi.Parsed, base: u64 } {
        const key, const base = blk: {
            const store = h.ctrl.lockEntities();
            defer h.ctrl.unlockEntities();
            const p = store.fromHandle(process) orelse return error.NoProcess;
            const module = p.moduleFromVaddr(vaddr) orelse return error.NoModule;
            const path = module.childFromKind(.debug_info_path) orelse return error.NoDebugInfo;
            break :blk .{ try h.di.keyFromPathTimestamp(path.string, path.timestamp), module.vaddr_range.min };
        };
        const r = try h.di.rdiFromKey(access, key, true, h.di.nowUs() + deadline_ms * 1000) orelse return error.NoDebugInfo;
        return .{ .r = r, .base = base };
    }

    /// The source line of `vaddr` in the process `process`: its file's
    /// normal path and its number.
    pub fn lineOf(h: *Harness, process: engine.Handle, vaddr: u64) !struct { file: []const u8, line: u32 } {
        var access: artifact.Access = .init(testing.allocator);
        defer access.close(testing.io);
        const at = try h.rdiAt(&access, process, vaddr);
        const line = at.r.lineFromVoff(vaddr - at.base);
        const file = at.r.normalPathFromSourceFile(at.r.sourceFileFromLine(line));
        return .{ .file = try h.arena().dupe(u8, file), .line = line.line_num };
    }

    /// The name of the procedure that holds `vaddr`.
    pub fn procedureName(h: *Harness, process: engine.Handle, vaddr: u64) ![]const u8 {
        var access: artifact.Access = .init(testing.allocator);
        defer access.close(testing.io);
        const at = try h.rdiAt(&access, process, vaddr);
        return h.arena().dupe(u8, at.r.nameFromProcedure(at.r.procedureFromVoff(vaddr - at.base)));
    }

    /// The value of the global variable `name`, of 32 bits, as the
    /// evaluator finds it at `stop`.
    pub fn globalInt(h: *Harness, stop: Event, name: []const u8) !i32 {
        var bytes: [4]u8 = undefined;
        if (h.ctrl.read(stop.parent, try h.globalVaddr(stop, name), &bytes) != 4) return error.CannotRead;
        return std.mem.readInt(i32, &bytes, .little);
    }

    pub fn globalVaddr(h: *Harness, stop: Event, name: []const u8) !u64 {
        var s: engine.eval_scope.Scope = undefined;
        try s.begin(h.arena(), h.ctrl, stop.parent, stop.entity, &.{.{}});
        defer s.end();
        return try s.address(name) orelse error.NoGlobal;
    }

    /// The first address of the procedure `name` in the module that holds
    /// `vaddr`.
    pub fn procedureVaddr(h: *Harness, process: engine.Handle, vaddr: u64, name: []const u8) !u64 {
        var access: artifact.Access = .init(testing.allocator);
        defer access.close(testing.io);
        const at = try h.rdiAt(&access, process, vaddr);
        const voff = at.r.firstVoffFromProcedure(at.r.procedureFromName(name));
        if (voff == 0) return error.NoProcedure;
        return at.base + voff;
    }
};

/// The 1-based number of the line marked `mark: name` in `src`.
pub fn markedLine(src_path: []const u8, name: []const u8) !u32 {
    var buf: [256]u8 = undefined;
    const want = try std.mem.print(&buf, "mark: {s}", .{name});
    const text = try Io.Dir.cwd().readFileAlloc(testing.io, src_path, testing.allocator, .limited(1 << 20));
    defer testing.allocator.free(text);
    var it = std.mem.splitScalar(u8, text, '\n');
    var n: u32 = 1;
    while (it.next()) |line| : (n += 1) {
        if (std.mem.endsWith(u8, std.mem.trimEnd(u8, line, "\r "), want)) return n;
    }
    return error.NoMark;
}

pub fn expectFileIs(file: []const u8, src: []const u8) !void {
    const name = Io.Dir.path.basename(src);
    if (!std.ascii.endsWithIgnoreCase(file, name)) {
        std.debug.print("engine test: line in {s}, wanted {s}\n", .{ file, name });
        return error.WrongFile;
    }
}
