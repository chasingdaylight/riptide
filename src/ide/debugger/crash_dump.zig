//! The command `open_crash_dump`, which asks for a crash dump's file and
//! shows the program as it was when the dump was written, by RIPTIDE's own
//! engine whatever the project's debug adapter (#704). The command is the
//! RAD Debugger's (`src/dbg_engine/dbg_engine.mdesk`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const debug = @import("../../debug/__root__.zig");
const ui = @import("../../ui/__root__.zig");
const watch_views = @import("watch/views.zig");
const Debugger = @import("Debugger.zig");
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;
const Spec = ui.commands.Spec;
const Status = ui.commands.Availability.Status;

pub const Kind = enum { open_crash_dump };

pub const specs = [_]Spec{
    .{ .name = "open_crash_dump", .display_name = "Open Crash Dump", .icon = .file_outline, .description = "Opens a crash dump file and recreates debuggee state at the time of the crash.", .search_tags = "minidump,dmp,postmortem" },
};

comptime {
    for (specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

/// Whether `path` is named as a crash dump is.
pub fn isDumpFile(path: []const u8) bool {
    const ext = std.Io.Dir.path.extension(path);
    return std.ascii.eqlIgnoreCase(ext, ".dmp") or std.ascii.eqlIgnoreCase(ext, ".mdmp");
}

/// A dump is opened one at a time, and beside no debug adapter's program.
pub fn status(fr: *const Frame, kind: Kind) Status {
    const d = &fr.debugger;
    return .{ .enabled = switch (kind) {
        .open_crash_dump => d.engine != null and d.dap.session == null and !d.waiting(),
    } };
}

/// Runs `kind` on the file `regs.string`, or asks for its path.
pub fn run(fr: *Frame, kind: Kind, regs: ui.commands.Regs, arena: Allocator) Allocator.Error!void {
    const io = fr.io orelse return;
    const d = &fr.debugger;
    if (!status(fr, kind).enabled) return fr.setStatus(if (d.engine == null)
        "The debugger is not there"
    else if (d.dap.session != null)
        "A crash dump is not opened while a debug adapter is used"
    else
        "The debugger is attaching to a process or opening a crash dump");
    const path = std.mem.trim(u8, regs.string, " \t\"");
    switch (kind) {
        .open_crash_dump => {
            if (path.len == 0) return watch_views.openQuery(fr, regs.tab, .open_crash_dump);
            if (!d.active()) try d.lines.renew(fr);
            try d.openCrashDump(try fr.projects.absolute(arena, io, path));
        },
    }
}

/// What the status bar says of the stop that ends the opening of a dump,
/// or null where its error says it.
pub fn opened(d: *const Debugger, arena: Allocator, why: []const u8, ev: debug.engine.Event) Allocator.Error!?[]const u8 {
    if (ev.parent.isZero()) return null;
    const name = std.Io.Dir.path.basename(d.dump_path.items);
    if (ev.cause != .interrupted_by_exception) return try arena.print("Opened the crash dump {s}", .{name});
    return try arena.print("Opened the crash dump {s}: {s}", .{ name, why });
}
