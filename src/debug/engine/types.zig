//! What the interface and the control thread say to each other: handles,
//! entity kinds, user breakpoints, messages and events. Ported from the
//! RAD Debugger's `dbg_engine/dbg_engine_core.h`, `dbg_engine_user.h` and
//! the entity table of `dbg_engine.mdesk` at d33d0a49 (MIT; Epic Games
//! Tools), without its remote servers: a handle is the demon's, one of a
//! crash dump, or one of a target behind a gdb server.

const std = @import("std");
const returned = @import("returned.zig");
const rstd = @import("rstd");
const exception_codes = @import("exception_codes.zig");
const Thrown = @import("thrown.zig").Thrown;

const demon = rstd.demon;
const Arch = rstd.arch.Arch;

/// `D_Handle` of the local demon: its handle of a process, thread or
/// module.
pub const Handle = demon.Handle;

/// Set in the index of a crash dump's handles, which the demon, that counts
/// its own from 0, never gets to.
const dump_bit: u32 = 1 << 31;

/// Whether `h` is of a crash dump: its process, a thread or a module
/// (`D_HandleKind_Dump`).
pub fn isDump(h: Handle) bool {
    return h.index & dump_bit != 0;
}

/// Set in the index of the handles of a target behind a gdb server.
const remote_bit: u32 = 1 << 30;

/// Whether `h` is of a target behind a gdb server (#820).
pub fn isRemote(h: Handle) bool {
    return !isDump(h) and h.index & remote_bit != 0;
}

/// Which of the engine's machines a handle is of (`Machines.zig`).
pub const Side = enum { local, dump, remote };

pub fn sideOf(h: Handle) Side {
    return if (isDump(h)) .dump else if (isRemote(h)) .remote else .local;
}

/// The handle `n` of the connection `gen`, and the number of one.
pub fn remoteHandle(n: u32, gen: u32) Handle {
    return .{ .index = n | remote_bit, .gen = gen };
}

pub fn remoteNumber(h: Handle) u32 {
    return h.index & ~remote_bit;
}

/// The handle `n` of the crash dumps', and the number of one.
pub fn dumpHandle(n: u32) Handle {
    return .{ .index = n | dump_bit, .gen = 1 };
}

pub fn dumpNumber(h: Handle) u32 {
    return h.index & ~dump_bit;
}

/// `D_MsgID`.
pub const MsgId = u64;

/// `D_EntityID`.
pub const EntityId = u32;

/// `D_EntityKindTable`, without `Server`.
pub const EntityKind = enum(u8) {
    null,
    root,
    process,
    thread,
    module,
    entry_point,
    launch_msg_id,
    debug_info_path,
    pending_thread_name,
    pending_thread_color,
    breakpoint,
    address_range_annotation,

    /// `d_entity_kind_display_string_table`.
    pub fn displayString(k: EntityKind) []const u8 {
        return switch (k) {
            .null => "",
            .root => "Root",
            .process => "Process",
            .thread => "Thread",
            .module => "Module",
            .entry_point => "Entry Point",
            .launch_msg_id => "Launch Message ID",
            .debug_info_path => "Debug Info Path",
            .pending_thread_name => "Pending Thread Name",
            .pending_thread_color => "Pending Thread Color",
            .breakpoint => "Breakpoint",
            .address_range_annotation => "Address Range Annotation",
        };
    }
};

/// `D_BreakpointFlags`.
pub const BreakpointFlags = packed struct(u32) {
    break_on_write: bool = false,
    break_on_read: bool = false,
    break_on_execute: bool = false,
    break_selected_thread_only: bool = false,
    /// RIPTIDE's (#871): of a breakpoint on a module, whether it stops as
    /// one is unloaded, not loaded.
    module_unload: bool = false,
    _: u27 = 0,

    pub fn any(f: BreakpointFlags) bool {
        return @as(u32, @bitCast(f)) != 0;
    }

    /// `d_dmn_trap_flags_from_breakpoint_flags`.
    pub fn trapFlags(f: BreakpointFlags) u32 {
        var r: u32 = 0;
        if (f.break_on_write) r |= demon.TrapFlags.break_on_write;
        if (f.break_on_read) r |= demon.TrapFlags.break_on_read;
        if (f.break_on_execute) r |= demon.TrapFlags.break_on_execute;
        return r;
    }

    /// `d_breakpoint_flags_from_dmn_trap_flags`.
    pub fn fromTrapFlags(flags: u32) BreakpointFlags {
        return .{
            .break_on_write = flags & demon.TrapFlags.break_on_write != 0,
            .break_on_read = flags & demon.TrapFlags.break_on_read != 0,
            .break_on_execute = flags & demon.TrapFlags.break_on_execute != 0,
        };
    }
};

/// `D_Breakpoint`: a file and line, or an address expression; one with a
/// condition stops where it is not 0 or has no value; or, RIPTIDE's (#871),
/// a module's name, at whose load or unload it stops.
pub const Breakpoint = struct {
    flags: BreakpointFlags = .{},
    id: u64 = 0,
    file_path: []const u8 = "",
    line: u32 = 0,
    vaddr_expr: []const u8 = "",
    /// `*` and `?` for any text, without regard to case; its path where it
    /// has a `/`. It is on no code then.
    module: []const u8 = "",
    condition: []const u8 = "",
    /// RIPTIDE's (#701): the hits it lets go by before it stops.
    ignore_hits: u64 = 0,
    /// RIPTIDE's (#701): what a hit says, as `output`, instead of stopping,
    /// each `{expression}` its value; empty for a stop.
    log_message: []const u8 = "",
    size: u64 = 0,
};

/// `D_TrapFlags`: what a trap of a step's trap net does when its thread
/// hits it.
pub const TrapFlags = packed struct(u32) {
    ignore_stack_pointer_check: bool = false,
    single_step_after_hit: bool = false,
    save_stack_pointer_before: bool = false,
    save_stack_pointer_after: bool = false,
    begin_spoof_mode: bool = false,
    end_stepping: bool = false,
    _: u26 = 0,

    pub fn with(a: TrapFlags, b: TrapFlags) TrapFlags {
        return @bitCast(@as(u32, @bitCast(a)) | @as(u32, @bitCast(b)));
    }
};

/// `D_Trap`.
pub const Trap = struct {
    flags: TrapFlags = .{},
    vaddr: u64 = 0,
};

/// `D_TrapNet`: a step's traps, and whether what they were made from was
/// read well.
pub const TrapNet = struct {
    traps: []const Trap = &.{},
    good_line_info: bool = false,
    good_read: bool = false,
    /// What the function a step out leaves is to return.
    returns: ?returned.Expected = null,
};

/// `D_MsgKind`, without remote servers.
pub const MsgKind = enum(u8) {
    null,
    launch,
    /// RIPTIDE's (#820): the image `cmd_line` names is debugged through the
    /// gdb server at `gdb`.
    connect,
    attach,
    open_crash_dump,
    kill,
    kill_all,
    detach,
    run,
    single_step,
    set_user_entry_points,
    set_module_debug_info_path,
    freeze_thread,
    thaw_thread,
    /// RIPTIDE's (#704): a crash dump of the process `parent`, as `entity`
    /// is selected, written to the new file `path`.
    write_crash_dump,
    /// RIPTIDE's (#752): the image at `path`, fetched, is that of `entity`, a
    /// crash dump's module.
    set_dump_image,
    /// RIPTIDE's: the engine's last, which lets go what was attached to
    /// and kills the rest.
    end,
};

/// `D_RunFlags`.
pub const RunFlags = packed struct(u32) {
    stop_on_entry_point: bool = false,
    /// RIPTIDE's (#864): the program is given the exception it is stopped at.
    give_exception: bool = false,
    _: u30 = 0,
};

/// `D_Msg`. `job`, `no_window`, `new_console` and `capture_output` are
/// RIPTIDE's: the job a launched program goes into, whether it starts without
/// a console window or with one of its own, and whether its standard output
/// and error come back as `output` events.
pub const Msg = struct {
    kind: MsgKind = .null,
    run_flags: RunFlags = .{},
    msg_id: MsgId = 0,
    entity: Handle = .zero,
    parent: Handle = .zero,
    os_id: u32 = 0,
    exit_code: u32 = 0,
    env_inherit: bool = true,
    debug_subprocesses: bool = false,
    path: []const u8 = "",
    cmd_line: []const []const u8 = &.{},
    env: []const []const u8 = &.{},
    entry_points: []const []const u8 = &.{},
    user_bps: []const Breakpoint = &.{},
    /// A step's trap net, in the target thread's process (`parent`).
    traps: []const Trap = &.{},
    /// A job object the job of a launched program nests in, for the tests'
    /// watchdogs; none in the window.
    job: ?*anyopaque = null,
    no_window: bool = false,
    new_console: bool = false,
    capture_output: bool = false,
    /// Where a gdb server is, `HOST:PORT`, and how far from its own addresses
    /// the image is loaded there.
    gdb: []const u8 = "",
    load_offset: u64 = 0,
    /// A crash dump has all the process's memory.
    full_memory: bool = false,
    /// `stdin_path`: the file a launched program reads as its standard
    /// input, an absolute path; none for its own.
    stdin_path: []const u8 = "",
    /// `exception_code_filters`: the codes whose first-chance exceptions stop.
    exception_filters: exception_codes.Filters = exception_codes.defaults(),

    /// `d_msg_deep_copy`.
    pub fn clone(m: Msg, arena: std.mem.Allocator) std.mem.Allocator.Error!Msg {
        var r = m;
        r.path = try arena.dupe(u8, m.path);
        r.stdin_path = try arena.dupe(u8, m.stdin_path);
        r.gdb = try arena.dupe(u8, m.gdb);
        r.cmd_line = try cloneStrings(arena, m.cmd_line);
        r.env = try cloneStrings(arena, m.env);
        r.entry_points = try cloneStrings(arena, m.entry_points);
        const bps = try arena.alloc(Breakpoint, m.user_bps.len);
        for (bps, m.user_bps) |*d, s| {
            d.* = s;
            d.file_path = try arena.dupe(u8, s.file_path);
            d.vaddr_expr = try arena.dupe(u8, s.vaddr_expr);
            d.module = try arena.dupe(u8, s.module);
            d.condition = try arena.dupe(u8, s.condition);
            d.log_message = try arena.dupe(u8, s.log_message);
        }
        r.user_bps = bps;
        r.traps = try arena.dupe(Trap, m.traps);
        return r;
    }
};

fn cloneStrings(arena: std.mem.Allocator, src: []const []const u8) std.mem.Allocator.Error![]const []const u8 {
    const r = try arena.alloc([]const u8, src.len);
    for (r, src) |*d, s| d.* = try arena.dupe(u8, s);
    return r;
}

/// `D_EventKind`, without memory, server and remote controller events.
pub const EventKind = enum(u8) {
    null,
    @"error",
    started,
    stopped,
    status,
    new_proc,
    new_thread,
    new_module,
    end_proc,
    end_thread,
    end_module,
    thread_frozen,
    thread_thawed,
    module_debug_info_path_change,
    debug_string,
    /// RIPTIDE's: what a launched program wrote to its standard output or
    /// error (`capture_output`), in `string`.
    output,
    /// RIPTIDE's (#701): a hit of the breakpoint `u64_code` whose condition
    /// let it, the hit `hits` since the launch, stopping or not.
    breakpoint_hit,
    /// RIPTIDE's (#698): the breakpoint `u64_code` has an address in a module
    /// loaded, or is at one.
    breakpoint_bound,
    /// RIPTIDE's (#704): the crash dump `string` was written.
    crash_dump_written,
    thread_name,
    thread_color,
    set_breakpoint,
    unset_breakpoint,
    set_vaddr_range_note,
};

/// `D_EventCause`.
pub const EventCause = enum(u8) {
    null,
    @"error",
    finished,
    entry_point,
    user_breakpoint,
    interrupted_by_trap,
    interrupted_by_exception,
    interrupted_by_halt,
    /// RIPTIDE's (#767): a machine, whose kernel's dump it is; `string` says
    /// which, `exception_code` is its number.
    interrupted_by_bug_check,

    /// `d_event_cause_from_dmn_event_kind`.
    pub fn fromDemon(kind: demon.EventKind) EventCause {
        return switch (kind) {
            .@"error" => .@"error",
            .exception => .interrupted_by_exception,
            .trap => .interrupted_by_trap,
            .halt => .interrupted_by_halt,
            else => .null,
        };
    }
};

/// `D_ExceptionKind`, the demon's (`d_exception_kind_from_dmn`).
pub const ExceptionKind = demon.ExceptionKind;

/// `D_Event`.
pub const Event = struct {
    kind: EventKind = .null,
    cause: EventCause = .null,
    exception_kind: ExceptionKind = .null,
    msg_id: MsgId = 0,
    entity: Handle = .zero,
    parent: Handle = .zero,
    arch: Arch = .null,
    u64_code: u64 = 0,
    os_id: u32 = 0,
    vaddr_rng: demon.Range = .{},
    rip_vaddr: u64 = 0,
    stack_base: u64 = 0,
    tls_root: u64 = 0,
    tls_index: u64 = 0,
    tls_offset: u64 = 0,
    timestamp: u64 = 0,
    exception_code: u32 = 0,
    rgba: u32 = 0,
    bp_flags: BreakpointFlags = .{},
    /// The breakpoint it stopped at is on a module, which `string` names.
    of_module: bool = false,
    hits: u64 = 0,
    string: []const u8 = "",
    /// What a C++ exception it stopped at threw.
    thrown: Thrown = .{},
};
