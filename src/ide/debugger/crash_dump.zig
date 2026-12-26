//! The command `open_crash_dump`, which asks for a crash dump's file and
//! shows the program as it was when the dump was written, through the debug
//! adapter the project names (#705), else by RIPTIDE's own engine (#704),
//! which `open_crash_dump_in_engine` always takes. The command is the
//! RAD Debugger's (`src/dbg_engine/dbg_engine.mdesk`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. And
//! `write_crash_dump`, RIPTIDE's own, which writes one of the program that
//! is stopped.

const std = @import("std");
const debug = @import("../../debug/__root__.zig");
const ui = @import("../../ui/__root__.zig");
const attach = @import("attach.zig");
const dap_link = @import("dap_link.zig");
const samePath = @import("../../project/__root__.zig").CompileCommands.samePath;
const watch_views = @import("watch/views.zig");
const Debugger = @import("Debugger.zig");
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;
const Spec = ui.commands.Spec;
const Status = ui.commands.Availability.Status;

pub const Kind = enum { open_crash_dump, open_crash_dump_in_engine, write_crash_dump };

pub const specs = [_]Spec{
    .{ .name = "open_crash_dump", .display_name = "Open Crash Dump", .icon = .file_outline, .description = "Opens a crash dump file and recreates debuggee state at the time of the crash.", .search_tags = "minidump,dmp,postmortem,kernel,bug check" },
    .{ .name = "open_crash_dump_in_engine", .display_name = "Open Crash Dump with RIPTIDE's Engine", .icon = .file_outline, .description = "Opens a crash dump file with RIPTIDE's own engine, not the project's debug adapter.", .search_tags = "minidump,dmp,postmortem,kernel,bug check" },
    .{ .name = "write_crash_dump", .display_name = "Write Crash Dump", .icon = .save, .description = "Writes a crash dump file of the stopped program, to be opened later.", .search_tags = "minidump,dmp,save,postmortem" },
};

comptime {
    for (specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

/// Whether `path` is named as a crash dump is.
pub fn isDumpFile(path: []const u8) bool {
    const ext = std.Io.Dir.path.extension(path);
    return std.ascii.eqlIgnoreCase(ext, ".dmp") or std.ascii.eqlIgnoreCase(ext, ".mdmp");
}

/// A dump is opened one at a time, and beside no debug adapter's program;
/// one is written of a program that is stopped. RIPTIDE's own engine is
/// offered apart only where the project names an adapter.
pub fn status(fr: *const Frame, kind: Kind) Status {
    const d = &fr.debugger;
    return .{ .enabled = switch (kind) {
        .open_crash_dump => (d.engine != null or dap_link.inUse(fr)) and d.dap.session == null and !d.waiting(),
        .open_crash_dump_in_engine => d.engine != null and dap_link.isNamed(fr) and d.dap.session == null and !d.waiting(),
        .write_crash_dump => d.engine != null and d.dap.session == null and d.stopped != null and !d.running and !d.onDump(),
    } };
}

/// Runs `kind` on the file `regs.string`, or asks for its path.
pub fn run(fr: *Frame, kind: Kind, regs: ui.commands.Regs, arena: Allocator) Allocator.Error!void {
    const io = fr.io orelse return;
    const d = &fr.debugger;
    if (!status(fr, kind).enabled) return fr.setStatus(if (d.engine == null)
        "The debugger is not there"
    else if (d.dap.session != null)
        "A debug adapter's programs have no crash dumps here"
    else if (kind == .write_crash_dump)
        "A crash dump is written of a program that is stopped"
    else if (!d.waiting())
        "The project names no debug adapter: Open Crash Dump uses RIPTIDE's engine"
    else
        "The debugger is attaching to a process or opening a crash dump");
    const path = std.mem.trim(u8, regs.string, " \t\"");
    switch (kind) {
        .open_crash_dump, .open_crash_dump_in_engine => {
            if (path.len == 0) return watch_views.openQuery(fr, regs.tab, if (kind == .open_crash_dump) .open_crash_dump else .open_crash_dump_in_engine);
            const full = try fr.projects.absolute(arena, io, path);
            if (try isOpen(fr, arena, full)) return fr.setStatus(try arena.print("The crash dump {s} is open already", .{std.Io.Dir.path.basename(full)}));
            if (!d.active()) try d.lines.renew(fr);
            if (kind == .open_crash_dump and dap_link.inUse(fr)) return dap_link.openDump(fr, arena, full);
            try d.openCrashDump(full);
        },
        .write_crash_dump => {
            if (path.len == 0) return watch_views.openQuery(fr, regs.tab, .write_crash_dump);
            const named = if (isDumpFile(path)) path else try arena.print("{s}.dmp", .{path});
            try d.writeCrashDump(try fr.projects.absolute(arena, io, named), fr.full_memory_crash_dumps);
            fr.setStatus(try arena.print("Writing the crash dump {s}", .{std.Io.Dir.path.basename(named)}));
        },
    }
}

/// Whether the dump `path` is open, a thread of it then selected; the
/// second click of a double click in the Files view opens it no second time.
fn isOpen(fr: *Frame, arena: Allocator, path: []const u8) Allocator.Error!bool {
    const d = &fr.debugger;
    const process = for (try attach.debugged(fr, arena)) |p| {
        if (debug.engine.isDump(p.handle) and samePath(p.name, path)) break p.handle;
    } else return false;
    if (d.running) return true;
    if (d.stopped) |s| if (s.process.eql(process)) return true;
    const thread = if (d.engine) |*e| t: {
        const store = e.ctrl.lockEntities();
        defer e.ctrl.unlockEntities();
        const p = store.fromHandle(process) orelse break :t null;
        const threads = try p.children(arena, .thread);
        break :t if (threads.len != 0) threads[0].handle else null;
    } else null;
    if (thread) |t| try d.selectThread(t, process);
    return true;
}

/// What the status bar says of the stop that ends the opening of a dump,
/// or null where its error says it.
pub fn opened(d: *const Debugger, arena: Allocator, why: []const u8, ev: debug.engine.Event) Allocator.Error!?[]const u8 {
    if (ev.parent.isZero()) return null;
    const name = std.Io.Dir.path.basename(d.dump_path.items);
    if (ev.cause != .interrupted_by_exception and ev.cause != .interrupted_by_bug_check) return try arena.print("Opened the crash dump {s}", .{name});
    return try arena.print("Opened the crash dump {s}: {s}", .{ name, why });
}
