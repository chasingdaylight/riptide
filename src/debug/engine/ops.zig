//! The control thread's target operations other than running: launch,
//! attach, kill, kill all, detach, and a module's new debug-info path.
//! Ported from the RAD Debugger's `dbg_engine/dbg_engine_ctrl.c`
//! (`d_ctrl_thread__launch`, `__attach`, `__kill`, `__kill_all`,
//! `__detach`, and `D_MsgKind_SetModuleDebugInfoPath` in
//! `d_ctrl_thread__entry_point`) at d33d0a49 (MIT; Epic Games Tools), on
//! this machine only.

const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");
const paths = @import("paths.zig");
const dumps = @import("dumps/open.zig");
const next_event = @import("next_event.zig");
const Ctrl = @import("Ctrl.zig");
const Remote = @import("remote/Remote.zig");
const output_pipe = @import("output_pipe.zig");

const Allocator = std.mem.Allocator;
const demon = rstd.demon;
const kernel32 = rstd.win32.kernel32;
const Msg = types.Msg;
const Handle = types.Handle;
const EventCause = types.EventCause;

/// `d_ctrl_thread__launch`: starts the program; its first events come
/// with the next run. The process ID, with the message's ID and entry
/// points, waits under the root for the process to appear. A program that
/// cannot be started is an error event with the message's ID, saying so as
/// `dmn_ctrl_launch` does. With `capture_output`, its standard output and
/// error go into a pipe that a reader of its own turns into `output` events.
/// With `stdin_path`, it reads that file as its standard input
/// (`ds_ctrl_launch`); one that cannot be opened is an error event. It is
/// in a job of its own, which ends it with the engine (`LaunchJobs.zig`).
pub fn launch(c: *Ctrl, arena: Allocator, m: *const Msg) !void {
    if (c.machines.remote.has()) return c.pushEvents(&.{.{ .kind = .@"error", .msg_id = m.msg_id, .string = "There was an error starting the program: " ++ beside_remote }});
    const stdin: ?std.Io.File = if (m.stdin_path.len == 0) null else std.Io.Dir.cwd().openFile(c.io, m.stdin_path, .{}) catch {
        const text = try arena.print("The standard input {s} could not be opened", .{m.stdin_path});
        return c.pushEvents(&.{.{ .kind = .@"error", .msg_id = m.msg_id, .string = text }});
    };
    defer if (stdin) |f| f.close(c.io);
    if (stdin) |f| if (kernel32.SetHandleInformation(f.handle, 1, .{ .INHERIT = 1 }) == 0) {
        const text = try arena.print("The standard input {s} could not be given to the program", .{m.stdin_path});
        return c.pushEvents(&.{.{ .kind = .@"error", .msg_id = m.msg_id, .string = text }});
    };
    const pipe: ?output_pipe.Pipe = if (m.capture_output) output_pipe.Pipe.make(c.io) else null;
    // the program has the write end; the read end is the reader's once it starts
    defer if (pipe) |p| {
        _ = kernel32.CloseHandle(p.write);
    };
    var reading = false;
    defer if (pipe) |p| if (!reading) {
        _ = kernel32.CloseHandle(p.read);
    };
    const out: ?*anyopaque = if (pipe) |p| p.write else null;
    try c.jobs.reserve(c.gpa);
    const job = rstd.windows.job.Job.create() catch {
        return c.pushEvents(&.{.{ .kind = .@"error", .msg_id = m.msg_id, .string = "There was an error starting the program: no job could be made for it" }});
    };
    var held = false;
    defer if (!held) job.close();
    const pid = c.machines.launch(.{
        .cmd_line = m.cmd_line,
        .path = m.path,
        .env = m.env,
        .inherit_env = m.env_inherit,
        .debug_subprocesses = m.debug_subprocesses,
        .no_window = m.no_window,
        .new_console = m.new_console,
        .job = m.job,
        .inner_job = job.handle,
        .stdin = if (stdin) |f| f.handle else null,
        .stdout = out,
        .stderr = out,
    }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            const program = if (m.cmd_line.len != 0) m.cmd_line[0] else "";
            const why = switch (err) {
                error.StartFailed => "Windows could not start it",
                error.CannotAssignJob => "it could not be put in the debugger's job",
                else => @errorName(err),
            };
            const text = try arena.print("There was an error starting {s}: {s}", .{ program, why });
            try c.pushEvents(&.{.{ .kind = .@"error", .msg_id = m.msg_id, .string = text }});
            return;
        },
    };
    c.jobs.add(pid, job);
    held = true;
    if (pipe) |p| {
        try output_pipe.start(c, p.read, m.msg_id);
        reading = true;
    }
    startCounts(c);
    c.launch_or_attach_counter += 1;
    const store = c.storeWriteBegin();
    defer c.storeWriteEnd();
    for (m.entry_points) |name| {
        const entry = try store.alloc(store.root, .entry_point, .null, .zero, pid);
        try store.equipString(entry, name);
    }
    // the reference makes this one for each entry point, so none without
    const id = try store.alloc(store.root, .launch_msg_id, .null, .zero, pid);
    id.src_msg_id = m.msg_id;
}

/// RIPTIDE's (#820): connects to the gdb server at `m.gdb`, whose target runs
/// the image `m.cmd_line` names; it comes with the next run, as a launched
/// program does. One that cannot be connected to is an error event with the
/// message's ID.
pub fn connect(c: *Ctrl, arena: Allocator, m: *const Msg) !void {
    const image = if (m.cmd_line.len != 0) m.cmd_line[0] else "";
    var why: []const u8 = "a target of its own is debugged alone";
    try c.attached.ensureUnusedCapacity(c.gpa, 1);
    const process = if (debugsLocal(c)) null else try c.machines.connect(arena, .{ .address = m.gdb, .image = image, .load_offset = m.load_offset }, &why);
    if (process == null) return c.pushEvents(&.{.{ .kind = .@"error", .msg_id = m.msg_id, .string = try arena.print("There was an error connecting to {s}: {s}", .{ m.gdb, why }) }});
    // RIPTIDE did not start it, so its end lets it go
    if (process) |p| c.attached.appendAssumeCapacity(p);
    startCounts(c);
    c.launch_or_attach_counter += 1;
    const store = c.storeWriteBegin();
    defer c.storeWriteEnd();
    for (m.entry_points) |name| {
        const e = try store.alloc(store.root, .entry_point, .null, .zero, Remote.pid);
        try store.equipString(e, name);
    }
    const id = try store.alloc(store.root, .launch_msg_id, .null, .zero, Remote.pid);
    id.src_msg_id = m.msg_id;
}

/// Whether a program on this machine is debugged or was just started.
fn debugsLocal(c: *Ctrl) bool {
    if (c.launch_or_attach_counter != 0) return !c.machines.remote.has();
    var it = c.store.root.first;
    while (it) |e| : (it = e.next) if (e.kind == .process and types.sideOf(e.handle) == .local) return true;
    return false;
}

const beside_remote = "a target behind a gdb server is debugged, which is debugged alone";

/// The breakpoints' hits are counted anew where nothing is debugged yet.
fn startCounts(c: *Ctrl) void {
    var it = c.store.root.first;
    while (it) |e| : (it = e.next) if (e.kind == .process and !types.isDump(e.handle)) return;
    c.hit_counts.map.clearRetainingCapacity();
    c.refused.clearRetainingCapacity();
}

/// `d_ctrl_thread__attach`: attaches and runs to the handshake, then stops
/// with no thread named. A process that cannot be attached to is an error
/// event after that, which the reference does not say.
pub fn attach(c: *Ctrl, arena: Allocator, m: *const Msg) !void {
    var why: []const u8 = "";
    if (c.machines.remote.has()) {
        why = beside_remote;
    } else if (c.machines.attach(m.os_id)) {} else |err| why = switch (err) {
        error.NotRunning => "it does not run, or a debugger has it already",
        error.AccessDenied => "Windows does not allow it",
        error.AttachFailed => "Windows could not attach to it",
    };
    const good = why.len == 0;
    if (good) {
        try c.attached.ensureUnusedCapacity(c.gpa, 1);
        startCounts(c);
        c.launch_or_attach_counter += 1;
        var unfrozen: [1]Handle = .{.zero};
        var ctrls: demon.RunCtrls = .{ .run_entities_are_processes = true, .run_entities_are_unfrozen = true };
        while (true) {
            const ev = try next_event.next(c, arena, m, &ctrls);
            switch (ev.kind) {
                .create_process => {
                    unfrozen[0] = ev.process;
                    ctrls.run_entities = &unfrozen;
                    c.attached.appendAssumeCapacity(ev.process);
                },
                .exit_process => if (ev.process.eql(unfrozen[0])) break,
                .halt, .exception, .@"error", .handshake_complete => break,
                else => {},
            }
        }
    }
    try c.pushEvents(&.{.{ .kind = .stopped, .cause = .finished, .msg_id = m.msg_id, .os_id = if (good) m.os_id else 0 }});
    if (!good) try c.pushEvents(&.{.{ .kind = .@"error", .msg_id = m.msg_id, .string = try arena.print("There was an error attaching to {s}: {s}", .{ if (m.path.len != 0) m.path else try arena.print("process {d}", .{m.os_id}), why }) }});
}

/// Runs the process `p` alone until it ends, an error, or a halt; the
/// cause of the stop.
fn waitForExit(c: *Ctrl, arena: Allocator, m: *const Msg, p: Handle) !EventCause {
    const only = [1]Handle{p};
    var ctrls: demon.RunCtrls = .{ .run_entities = &only, .run_entities_are_processes = true, .run_entities_are_unfrozen = true };
    while (true) {
        const ev = try next_event.next(c, arena, m, &ctrls);
        switch (ev.kind) {
            .exit_process => if (ev.process.eql(p)) return .finished,
            .@"error" => return .@"error",
            .halt => if (!c.ending) return .interrupted_by_halt,
            else => {},
        }
    }
}

/// A crash dump closed, as Kill and Detach of its process do.
fn closeDump(c: *Ctrl, arena: Allocator, m: *const Msg) !void {
    try dumps.close(c, arena, m, m.entity);
    try c.pushEvents(&.{.{ .kind = .stopped, .cause = .finished, .msg_id = m.msg_id }});
}

/// `d_ctrl_thread__kill`.
pub fn kill(c: *Ctrl, arena: Allocator, m: *const Msg) !void {
    if (types.isDump(m.entity)) return closeDump(c, arena, m);
    var cause: EventCause = .finished;
    const worked = c.machines.kill(m.entity, m.exit_code);
    if (worked) cause = try waitForExit(c, arena, m, m.entity);
    try c.pushEvents(&.{.{ .kind = .stopped, .cause = cause, .msg_id = m.msg_id, .entity = if (worked) m.entity else .zero }});
}

/// `d_ctrl_thread__kill_all`.
pub fn killAll(c: *Ctrl, arena: Allocator, m: *const Msg) !void {
    try dumps.closeAll(c, arena, m);
    var tasks: std.ArrayList(Handle) = .empty;
    for (try c.store.ofKind(arena, .process)) |p| try tasks.append(arena, p.handle);
    var cause: EventCause = .finished;
    var ctrls: demon.RunCtrls = .{};
    if (tasks.items.len != 0) while (true) {
        var i: usize = 0;
        while (i < tasks.items.len) {
            if (c.machines.kill(tasks.items[i], m.exit_code)) {
                _ = tasks.swapRemove(i);
            } else i += 1;
        }
        const ev = try next_event.next(c, arena, m, &ctrls);
        switch (ev.kind) {
            .create_process => try tasks.append(arena, ev.process),
            .@"error" => {
                cause = .@"error";
                break;
            },
            .halt => if (!c.ending) {
                cause = .interrupted_by_halt;
                break;
            },
            else => {},
        }
        if (c.store.count(.process) == 0) break;
    };
    try c.pushEvents(&.{.{ .kind = .stopped, .cause = cause, .msg_id = m.msg_id }});
}

/// `d_ctrl_thread__detach`; a process that cannot be let go stays, where
/// the reference runs it on until it ends. One that was launched, or started
/// by one that was, outlives the engine from then on.
pub fn detach(c: *Ctrl, arena: Allocator, m: *const Msg) !void {
    if (types.isDump(m.entity)) return closeDump(c, arena, m);
    const pid = if (c.store.fromHandle(m.entity)) |p| p.os_id else 0;
    // before it runs on, and may start another
    const free = if (types.isRemote(m.entity)) true else if (c.jobs.letGo(c.gpa, pid)) true else |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CannotLetGo => false,
    };
    const worked = try c.machines.detach(m.entity);
    const cause: EventCause = if (worked) try waitForExit(c, arena, m, m.entity) else .finished;
    try c.pushEvents(&.{.{ .kind = .stopped, .cause = cause, .msg_id = m.msg_id, .entity = if (worked) m.entity else .zero }});
    if (!worked) try c.pushEvents(&.{.{ .kind = .@"error", .msg_id = m.msg_id, .string = "The process could not be detached from" }});
    if (worked and !free) try c.pushEvents(&.{.{ .kind = .@"error", .msg_id = m.msg_id, .string = "The process was detached from, but it ends when RIPTIDE closes" }});
}

/// The engine ends: the processes attached to are let go, the others
/// killed. The reference asks before it closes, then ends them all.
pub fn end(c: *Ctrl, arena: Allocator, m: *const Msg) !void {
    c.ending = true;
    for (c.attached.items) |p| {
        if (try c.machines.detach(p)) _ = try waitForExit(c, arena, m, p);
    }
    try killAll(c, arena, m);
}

/// `D_MsgKind_SetModuleDebugInfoPath`: closes the old debug info, opens
/// the new.
pub fn setModuleDebugInfoPath(c: *Ctrl, arena: Allocator, m: *const Msg) !void {
    const module = c.store.fromHandle(m.entity) orelse return;
    const old = try c.dbgiKeyFromModule(module);
    if (!old.isZero()) c.di.close(old, false);
    const path = try paths.normalized(arena, m.path);
    const timestamp = paths.props(c.io, path).modified;
    if (path.len != 0) try c.di.open(try c.di.keyFromPathTimestamp(path, timestamp));
    try c.pushEvents(&.{.{ .kind = .module_debug_info_path_change, .msg_id = m.msg_id, .entity = m.entity, .string = path, .timestamp = timestamp }});
}
