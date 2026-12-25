//! Opening a crash dump, which makes its process, threads and modules as
//! the dump has them, and closing it. Ported from the RAD Debugger's
//! `dbg_engine/dbg_engine_ctrl.c` (`d_ctrl_thread__open_crash_dump`,
//! `d_ctrl_thread__close_dump_process`) at d33d0a49 (MIT; Epic Games
//! Tools). Unlike there, a file that cannot be opened makes no process, the
//! stop says all a live exception's does, and the module's debug info is the
//! one the dump names, not its image's.

// cspell:ignore vsize vranges
const std = @import("std");
const rstd = @import("rstd");
const types = @import("../types.zig");
const next_event = @import("../next_event.zig");
const info_mod = @import("../../info/__root__.zig");
const paths = @import("../paths.zig");
const Ctrl = @import("../Ctrl.zig");
const Mapped = @import("Mapped.zig");
const Store = @import("Store.zig");

const Allocator = std.mem.Allocator;
const demon = rstd.demon;
const pe = rstd.pe;
const Event = types.Event;
const Msg = types.Msg;
const Handle = types.Handle;

/// The most of an image's headers read from a dump, a page.
const header_size = 4096;

// winnt.h's STATUS_* and MSVC's code of a C++ exception
const access_violation: u32 = 0xc0000005;
const in_page_error: u32 = 0xc0000006;
const breakpoint: u32 = 0x80000003;
const single_step: u32 = 0x80000004;
const cpp_throw: u32 = 0xe06d7363;

/// `D_MsgKind_OpenCrashDump`: the events of the process and its stop, or an
/// error after a stop that names nothing.
pub fn open(c: *Ctrl, arena: Allocator, m: *const Msg) !void {
    const why = try add(c, arena, m) orelse return;
    const text = try arena.print("The crash dump {s} could not be opened: {s}", .{ paths.fileName(m.path), why });
    try c.pushEvents(&.{
        .{ .kind = .stopped, .cause = .finished, .msg_id = m.msg_id },
        .{ .kind = .@"error", .msg_id = m.msg_id, .string = text },
    });
}

/// Opens it, or says why not.
fn add(c: *Ctrl, arena: Allocator, m: *const Msg) !?[]const u8 {
    const path = try paths.normalized(arena, m.path);
    var file = Mapped.open(c.io, path) orelse return "it cannot be read";
    const o = c.dumps.add(file, paths.folder(path)) catch |err| {
        file.close(c.io);
        return switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            error.NotAMinidump => "it is not a Windows minidump",
            error.TruncatedHeader => "it is cut short",
        };
    };
    if (o.dump.arch() != .x64) {
        c.dumps.close(o.process());
        return "only dumps of 64-bit programs can be debugged currently";
    }

    const process = o.process();
    var out: std.ArrayList(Event) = .empty;
    try out.append(arena, .{ .kind = .new_proc, .msg_id = m.msg_id, .entity = process, .arch = .x64, .string = path });
    for (o.dump.threads, 0..) |t, i| {
        const regs = o.regs(i);
        try out.append(arena, .{
            .kind = .new_thread,
            .msg_id = m.msg_id,
            .entity = o.thread(i),
            .parent = process,
            .arch = .x64,
            .os_id = t.id,
            .stack_base = t.stack.max,
            .tls_root = Store.tlsRoot(t.teb),
            .rip_vaddr = if (regs) |r| r.rip else 0,
        });
        if (t.name.len != 0) try out.append(arena, .{ .kind = .thread_name, .msg_id = m.msg_id, .entity = o.thread(i), .parent = process, .string = t.name });
    }
    try c.pushEvents(out.items);
    out.clearRetainingCapacity();
    for (0..o.dump.modules.len) |i| try addModule(c, arena, m, o, i, paths.folder(path), &out);
    try c.pushEvents(out.items);
    try c.pushEvents(&.{stopOf(o, m.msg_id)});
    return null;
}

/// Why and where the process was stopped when the dump was written; its
/// first thread where the dump does not say.
fn stopOf(o: *const Store.Open, msg_id: types.MsgId) Event {
    var ev: Event = .{ .kind = .stopped, .cause = .finished, .msg_id = msg_id, .parent = o.process() };
    if (o.dump.threads.len != 0) {
        ev.entity = o.thread(0);
        if (o.regs(0)) |r| ev.rip_vaddr = r.rip;
    }
    const e = o.dump.exception orelse return ev;
    const i = for (o.dump.threads, 0..) |t, i| {
        if (t.id == e.thread_id) break i;
    } else return ev;
    ev.entity = o.thread(i);
    ev.rip_vaddr = if (o.regs(i)) |r| r.rip else e.address;
    // no exception, as `next_event` has it of a program that runs
    ev.cause = if (e.code == breakpoint or e.code == single_step) .interrupted_by_trap else .interrupted_by_exception;
    ev.exception_code = e.code;
    const p = e.params();
    if ((e.code == access_violation or e.code == in_page_error) and p.len >= 2) {
        ev.exception_kind = switch (p[0]) {
            0 => .memory_read,
            1 => .memory_write,
            8 => .memory_execute,
            else => .null,
        };
        ev.vaddr_rng = .{ .min = p[1], .max = p[1] };
    }
    if (e.code == cpp_throw) ev.exception_kind = .cpp_throw;
    return ev;
}

fn addModule(c: *Ctrl, arena: Allocator, m: *const Msg, o: *Store.Open, i: usize, folder: []const u8, out: *std.ArrayList(Event)) Allocator.Error!void {
    const module = &o.dump.modules[i];
    const file = &o.modules[i];
    const base = module.range.min;
    var mi: demon.ModuleInfo = .{
        .arch = .x64,
        .vsize = module.range.len(),
        .module_path = file.path,
        .debug_info_path = module.codeview.path,
        .debug_info_guid = @bitCast(std.mem.toBytes(module.codeview.guid)),
        .debug_info_age = module.codeview.age,
    };
    var headers: [header_size]u8 = undefined;
    const from_memory: ?pe.BinInfo = if (file.image != null) null else pe.BinInfo.init(arena, headers[0..@intCast(c.dumps.read(o.process(), base, &headers))]) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.NotPe, error.TruncatedHeader, error.UnknownOptionalHeader => null,
    };
    if (if (file.image) |*x| &x.info else if (from_memory) |*x| x else null) |info| {
        mi.entry_point_voff = info.entry_point;
        const pdata = info.data_dir_vranges[@backingInt(pe.DataDirectoryIndex.exceptions)];
        if (pdata.len() != 0) mi.pe_intel_pdatas_vaddr_range = .{ .min = base + pdata.min, .max = base + pdata.max };
        // DWARF is in the image itself
        if (file.image != null and module.codeview.magic == 0) mi.debug_info_path = file.path;
        const tls = info.data_dir_vranges[@backingInt(pe.DataDirectoryIndex.tls)];
        if (tls.len() != 0) if (value(pe.format.TlsHeader64, c, o, base + tls.min)) |h| if (value(u32, c, o, h.index_address)) |index| {
            mi.tls_index = index;
            file.tls_index = index;
        };
    }
    try next_event.loadModule(c, arena, m, .{
        .kind = .load_module,
        .process = o.process(),
        .module = o.module(i),
        .arch = .x64,
        .address = base,
        .size = module.range.len(),
        .string = file.path,
        .module_info = &mi,
    }, .{ .folder = folder, .has_image = file.image != null }, out);
}

fn value(comptime T: type, c: *Ctrl, o: *const Store.Open, vaddr: u64) ?T {
    var out: T = undefined;
    const bytes = std.mem.asBytes(&out);
    return if (c.dumps.read(o.process(), vaddr, bytes) == bytes.len) out else null;
}

/// `d_ctrl_thread__close_dump_process`: its modules and then the process
/// end, and the file is let go.
pub fn close(c: *Ctrl, arena: Allocator, m: *const Msg, process: Handle) !void {
    const p = c.store.fromHandle(process) orelse return;
    var out: std.ArrayList(Event) = .empty;
    var keys: std.ArrayList(info_mod.Key) = .empty;
    for (try p.children(arena, .module)) |module| {
        c.modules.evict(module.handle);
        try keys.append(arena, try c.dbgiKeyFromModule(module));
        try out.append(arena, .{ .kind = .end_module, .msg_id = m.msg_id, .entity = module.handle });
    }
    try out.append(arena, .{ .kind = .end_proc, .msg_id = m.msg_id, .entity = process });
    try c.pushEvents(out.items);
    for (keys.items) |k| if (!k.isZero()) c.di.close(k, false);
    c.dumps.close(process);
}

/// Closes every dump open.
pub fn closeAll(c: *Ctrl, arena: Allocator, m: *const Msg) !void {
    for (try c.store.ofKind(arena, .process)) |p| {
        const h = p.handle;
        if (types.isDump(h)) try close(c, arena, m, h);
    }
}
