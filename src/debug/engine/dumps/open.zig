//! Opening a crash dump, which makes its process, threads and modules as
//! the dump has them, and closing it. Ported from the RAD Debugger's
//! `dbg_engine/dbg_engine_ctrl.c` (`d_ctrl_thread__open_crash_dump`,
//! `d_ctrl_thread__close_dump_process`) at d33d0a49 (MIT; Epic Games
//! Tools). Unlike there, a file that cannot be opened makes no process, the
//! stop says all a live exception's does, and the module's debug info is the
//! one the dump names, not its image's.

const std = @import("std");
const rstd = @import("rstd");
const types = @import("../types.zig");
const thrown = @import("../thrown.zig");
const next_event = @import("../next_event.zig");
const info_mod = @import("../../info/__root__.zig");
const export_names = @import("../export_names.zig");
const module_info = @import("../module_info.zig");
const ops = @import("../ops.zig");
const paths = @import("../paths.zig");
const Ctrl = @import("../Ctrl.zig");
const Mapped = @import("../../Mapped.zig");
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
// what 32-bit code raises instead of the two in a 64-bit Windows
const wx86_breakpoint: u32 = 0x4000001f;
const wx86_single_step: u32 = 0x4000001e;
const cpp_throw = thrown.msvc_throw;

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
    const o = c.machines.dumps.add(file, paths.folder(path), if (c.di.symbols) |*s| s else null) catch |err| {
        file.close(c.io);
        return switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            error.NotAMinidump => "it is no crash dump of Windows",
            error.TruncatedHeader => "it is cut short",
            error.UnsupportedMachine => "only kernel dumps of x64 machines can be debugged currently",
            error.UnsupportedKind => "a kernel dump of its kind cannot be read",
            error.Encrypted => "it is encrypted",
            error.BadPageList, error.NotAKernelDump => "it does not say which memory it has",
        };
    };
    if (o.arch != .x64 and o.arch != .x86) {
        c.machines.dumps.close(o.process());
        return "only dumps of x64 and x86 programs can be debugged currently";
    }

    const process = o.process();
    var out: std.ArrayList(Event) = .empty;
    try out.append(arena, .{ .kind = .new_proc, .msg_id = m.msg_id, .entity = process, .arch = o.arch, .string = path });
    for (0..o.dump.threads) |i| {
        const regs = o.regs(i);
        try out.append(arena, .{
            .kind = .new_thread,
            .msg_id = m.msg_id,
            .entity = o.thread(i),
            .parent = process,
            .arch = o.arch,
            .os_id = o.dump.threadId(i),
            .stack_base = o.stackBase(i),
            .tls_root = o.tlsRoot(i),
            .rip_vaddr = if (regs) |r| r.rip else 0,
        });
        const name = try o.dump.threadName(arena, i);
        if (name.len != 0) try out.append(arena, .{ .kind = .thread_name, .msg_id = m.msg_id, .entity = o.thread(i), .parent = process, .string = name });
    }
    try c.pushEvents(out.items);
    out.clearRetainingCapacity();
    for (0..o.dump.modules.len) |i| try addModule(c, arena, m, o, i, paths.folder(path), &out);
    try c.pushEvents(out.items);
    if (c.di.symbols != null) if (c.images.start()) |_| c.machines.dumps.fetchImages(o) else |_| {};
    var stop = switch (o.dump.of) {
        .program => |*p| stopOf(o, p, m.msg_id),
        .kernel => |*k| try bugCheckStop(o, k, arena, m.msg_id),
    };
    if (stop.cause == .interrupted_by_exception) if (o.dump.of.program.exception) |e| {
        stop.thrown = try thrown.read(c, arena, process, e.code, e.params());
    };
    try c.pushEvents(&.{stop});
    return null;
}

/// Why and where the process was stopped when the dump was written; its
/// first thread where the dump does not say.
fn stopOf(o: *const Store.Open, dump: *const rstd.minidump.Dump, msg_id: types.MsgId) Event {
    var ev: Event = .{ .kind = .stopped, .cause = .finished, .msg_id = msg_id, .parent = o.process() };
    if (o.dump.threads != 0) {
        ev.entity = o.thread(0);
        if (o.regs(0)) |r| ev.rip_vaddr = r.rip;
    }
    const e = dump.exception orelse return ev;
    const i = for (dump.threads, 0..) |t, i| {
        if (t.id == e.thread_id) break i;
    } else return ev;
    ev.entity = o.thread(i);
    ev.rip_vaddr = if (o.regs(i)) |r| r.rip else e.address;
    // no exception, as `next_event` has it of a program that runs
    ev.cause = switch (e.code) {
        breakpoint, single_step, wx86_breakpoint, wx86_single_step => .interrupted_by_trap,
        else => .interrupted_by_exception,
    };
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

/// The stop of a machine, at the processor that made the bug check.
fn bugCheckStop(o: *const Store.Open, dump: *const rstd.kerneldump.Dump, arena: Allocator, msg_id: types.MsgId) Allocator.Error!Event {
    const text = try o.dump.bugCheck(arena);
    return .{
        .kind = .stopped,
        .cause = if (text.len != 0) .interrupted_by_bug_check else .finished,
        .msg_id = msg_id,
        .parent = o.process(),
        .entity = o.thread(dump.stopped),
        .rip_vaddr = if (o.regs(dump.stopped)) |r| r.rip else 0,
        .exception_code = dump.bug_check.code,
        .string = text,
    };
}

/// Adds module `i`, once: the program itself is twice in the dump of a 32-bit
/// one, whose 64-bit side knows it too.
fn addModule(c: *Ctrl, arena: Allocator, m: *const Msg, o: *Store.Open, i: usize, folder: []const u8, out: *std.ArrayList(Event)) Allocator.Error!void {
    const module = &o.dump.modules[i];
    const file = &o.modules[i];
    const base = module.range.min;
    const kernel = o.dump.isKernel();
    const cv = if (kernel and module.codeview.magic == 0) try namedByImage(file, arena) orelse module.codeview else module.codeview;
    for (o.dump.modules[0..i]) |before| if (before.range.min == base) return;
    var mi: demon.ModuleInfo = .{
        .arch = o.arch,
        .vsize = module.range.len(),
        .module_path = file.path,
        .debug_info_path = cv.path,
        .debug_info_guid = @bitCast(std.mem.toBytes(cv.guid)),
        .debug_info_age = cv.age,
    };
    var headers: [header_size]u8 = undefined;
    const from_memory: ?pe.BinInfo = if (file.image != null) null else pe.BinInfo.init(arena, headers[0..@intCast(c.machines.dumps.read(o.process(), base, &headers))]) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.NotPe, error.TruncatedHeader, error.UnknownOptionalHeader => null,
    };
    if (if (file.image) |*x| &x.info else if (from_memory) |*x| x else null) |info| {
        mi.entry_point_voff = info.entry_point;
        if (pdataOf(info, base)) |r| mi.pe_intel_pdatas_vaddr_range = r;
        // DWARF is in the image itself
        if (file.image != null and cv.magic == 0) mi.debug_info_path = file.path;
        if (tlsIndexOf(c, o, info, base)) |index| {
            mi.tls_index = index;
            file.tls_index = index;
        }
    }
    try next_event.loadModule(c, arena, m, .{
        .kind = .load_module,
        .process = o.process(),
        .module = o.module(i),
        .arch = o.arch,
        .address = base,
        .size = module.range.len(),
        .string = file.path,
        .module_info = &mi,
    }, .{ .folder = folder, .has_image = file.image != null, .fetch = !kernel or i == 0 }, out);
}

/// `set_dump_image`: what is read of a module's image as it loads, now that
/// there is one.
pub fn setImage(c: *Ctrl, arena: Allocator, m: *const Msg) !void {
    const o = c.machines.dumps.of(m.entity) orelse return;
    const i = o.moduleIndex(m.entity) orelse return;
    if (!try c.machines.dumps.setImage(o, i, m.path)) return;
    const file = &o.modules[i];
    const info = &(file.image orelse return).info;
    const base = o.dump.modules[i].range.min;
    if (tlsIndexOf(c, o, info, base)) |index| c.machines.dumps.setTlsIndex(file, index);
    var known = try c.modules.get(arena, m.entity);
    known.entry_point_voff = info.entry_point;
    if (pdataOf(info, base)) |r| {
        const pdatas = try arena.alloc(u8, @intCast(r.max - r.min));
        known.pdatas = pdatas[0..@intCast(c.read(o.process(), r.min, pdatas))];
    }
    if (paths.props(c.io, known.local_debug_info_path).modified == 0) known.exports = try export_names.read(c, arena, o.process(), base);
    // a small kernel dump does not have the headers, which name the PDB
    const named = if (known.dbg_name.len == 0) try namedByImage(file, arena) else null;
    if (named) |cv| {
        known.dbg_name = paths.fileName(cv.path);
        known.dbg_guid = @bitCast(std.mem.toBytes(cv.guid));
        known.dbg_age = cv.age;
    }
    try c.modules.store(m.entity, known);
    if (named != null) try openNamed(c, arena, m, &known);
}

/// The PDB that the image of `file` names, where it is there and names one.
fn namedByImage(file: *const Store.ModuleFile, arena: Allocator) Allocator.Error!?pe.CodeView {
    return (&(file.image orelse return null)).codeView(arena);
}

/// Opens the PDB `known` names, in the symbol stores or fetched.
fn openNamed(c: *Ctrl, arena: Allocator, m: *const Msg, known: *const module_info.Info) !void {
    const p = if (c.di.symbols) |*s| try s.places(arena, known.dbg_name, known.dbg_guid, known.dbg_age) else return;
    const here = for (p.folders) |x| {
        if (paths.props(c.io, x).size != 0) break x;
    } else if (p.download or paths.props(c.io, p.cache).size != 0) p.cache else return;
    try ops.setModuleDebugInfoPath(c, arena, &.{ .msg_id = m.msg_id, .entity = m.entity, .path = here });
}

/// Where a module's x64 unwind data is; null for none.
fn pdataOf(info: *const pe.BinInfo, base: u64) ?demon.Range {
    const r = info.data_dir_vranges[@backingInt(pe.DataDirectoryIndex.exceptions)];
    return if (r.len() != 0) .{ .min = base + r.min, .max = base + r.max } else null;
}

fn tlsIndexOf(c: *Ctrl, o: *const Store.Open, info: *const pe.BinInfo, base: u64) ?u32 {
    const tls = info.data_dir_vranges[@backingInt(pe.DataDirectoryIndex.tls)];
    if (tls.len() == 0) return null;
    const at = if (info.is_pe32)
        (value(pe.format.TlsHeader32, c, o, base + tls.min) orelse return null).index_address
    else
        (value(pe.format.TlsHeader64, c, o, base + tls.min) orelse return null).index_address;
    return value(u32, c, o, at);
}

fn value(comptime T: type, c: *Ctrl, o: *const Store.Open, vaddr: u64) ?T {
    var out: T = undefined;
    const bytes = std.mem.asBytes(&out);
    return if (c.machines.dumps.read(o.process(), vaddr, bytes) == bytes.len) out else null;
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
    c.machines.dumps.close(process);
}

/// Closes every dump open.
pub fn closeAll(c: *Ctrl, arena: Allocator, m: *const Msg) !void {
    for (try c.store.ofKind(arena, .process)) |p| {
        const h = p.handle;
        if (types.isDump(h)) try close(c, arena, m, h);
    }
}
