//! The commands `attach`, which asks for a process that runs, and
//! `detach`, which lets a debuggee go on by itself, through RIPTIDE's
//! engine (#603) or a debug adapter (#552). The commands are the RAD
//! Debugger's (`src/dbg_engine/dbg_engine.mdesk`), and the list of
//! processes its `unattached_processes` (`src/raddbg/raddbg_eval.c`),
//! commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games
//! Tools.

const std = @import("std");
const ProcessIter = @import("rstd").demon.Demon.ProcessIter;
const debug = @import("../../debug/__root__.zig");
const ui = @import("../../ui/__root__.zig");
const dap_link = @import("dap_link.zig");
const snapshot = @import("snapshot.zig");
const Frame = @import("../Frame.zig");
const engine = debug.engine;

const Allocator = std.mem.Allocator;
const Item = ui.commands.Item;
const Spec = ui.commands.Spec;
const Status = ui.commands.Availability.Status;

pub const Kind = enum { attach, detach };

pub const specs = [_]Spec{
    .{ .name = "attach", .display_name = "Attach", .icon = .scheduler, .description = "Attaches to a process that is already running on the local machine.", .search_tags = "process,debug" },
    .{ .name = "detach", .display_name = "Detach", .description = "Detaches the specified attached process(es)." },
};

comptime {
    for (specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

/// The lister's tag for the processes that run.
pub const processes_tag = "unattached_processes";

/// The lister's tag for the processes debugged.
pub const debuggees_tag = "attached_processes";

/// Attach to one process at a time; Detach where a debuggee can be let go.
pub fn status(fr: *const Frame, kind: Kind) Status {
    const d = &fr.debugger;
    if (dap_link.inUse(fr)) return .{ .enabled = switch (kind) {
        .attach => true,
        .detach => dap_link.canDetach(fr),
    } };
    return .{ .enabled = switch (kind) {
        .attach => d.engine != null and !d.waiting(),
        .detach => d.engine != null and d.processes != 0 and !d.waiting() and !d.detaching,
    } };
}

/// Runs `kind` on the process whose ID `regs.string` is, or Detach on the
/// crash dump whose file it is, which closes it. With none given,
/// Attach asks for one; Detach takes the selected thread's or the only
/// one, and asks where there are several and none is selected.
pub fn run(fr: *Frame, kind: Kind, regs: ui.commands.Regs, arena: Allocator) Allocator.Error!void {
    if (!status(fr, kind).enabled) return fr.setStatus(switch (kind) {
        .attach => if (fr.debugger.attaching) "A process is being attached to" else "The debugger is not there",
        .detach => "Nothing that can be detached is debugged",
    });
    const adapter = dap_link.inUse(fr);
    const pid: ?u32 = std.fmt.parseInt(u32, std.mem.trim(u8, regs.string, " \t"), 10) catch null;
    switch (kind) {
        .detach => {
            if (adapter) return dap_link.detach(fr, dap_link.toDetach(fr, pid) orelse return ask(fr, debuggees_tag, regs));
            const process = try debuggee(fr, arena, pid, regs.string) orelse return ask(fr, debuggees_tag, regs);
            try fr.debugger.detach(process);
        },
        .attach => {
            const id = pid orelse return ask(fr, processes_tag, regs);
            const name = try nameOf(arena, id);
            if (!fr.debugger.active()) try fr.debugger.lines.renew(fr);
            if (adapter) return dap_link.attach(fr, arena, id, name);
            if (!fr.debugger.active()) if (fr.projects.current) |*p| p.settings.debugging.resetHits();
            try fr.debugger.attach(id, name);
        },
    }
}

fn ask(fr: *Frame, tag: []const u8, regs: ui.commands.Regs) void {
    fr.lister.openItems(tag, regs.ui_key);
    fr.panel_frame.menu_bar.leave();
}

/// The engine's processes, in `arena`.
pub fn debugged(fr: *Frame, arena: Allocator) Allocator.Error![]const snapshot.Entity {
    const e = fr.debugger.engine orelse return &.{};
    const all = blk: {
        const store = e.ctrl.lockEntities();
        defer e.ctrl.unlockEntities();
        break :blk try snapshot.entitiesOf(arena, store);
    };
    var out: std.ArrayList(snapshot.Entity) = .empty;
    for (all) |x| if (x.schema == .process) try out.append(arena, x);
    return out.items;
}

/// The process Detach is of: that of ID `pid` or the crash dump of the file
/// `file`, else the selected thread's, else the only one.
fn debuggee(fr: *Frame, arena: Allocator, pid: ?u32, file: []const u8) Allocator.Error!?engine.Handle {
    const list = try debugged(fr, arena);
    for (list) |x| {
        if (engine.isDump(x.handle) and std.mem.eql(u8, x.name, file)) return x.handle;
        if (pid) |id| {
            if (x.os_id == id and !engine.isDump(x.handle)) return x.handle;
        } else if (fr.debugger.stopped) |s| {
            if (x.handle.eql(s.process)) return x.handle;
        }
    }
    return if (pid == null and list.len == 1) list[0].handle else null;
}

/// The name of the program process `pid` runs; empty where not known.
fn nameOf(arena: Allocator, pid: u32) Allocator.Error![]const u8 {
    var it: ProcessIter = .init();
    defer it.deinit();
    while (try it.next(arena)) |p| if (p.pid == pid) return p.name;
    return "";
}

/// The lister's rows of the processes debugged, choosing one letting it go.
pub fn debuggeeItems(fr: *Frame, arena: Allocator) Allocator.Error![]const Item {
    var out: std.ArrayList(Item) = .empty;
    // an adapter's by the session's number, as it may not say the ID
    if (dap_link.inUse(fr)) {
        for (fr.debugger.dap.members.items) |m| if (m.session.canDetach()) {
            const s = m.session;
            try out.append(arena, .{
                .name = std.Io.Dir.path.basename(s.program),
                .detail = if (s.process_id != 0) try arena.print("{d}", .{s.process_id}) else "",
                .command = "detach",
                .string = try arena.print("{d}", .{s.number}),
            });
        };
        return out.items;
    }
    for (try debugged(fr, arena)) |x| {
        if (engine.isDump(x.handle)) {
            try out.append(arena, .{ .name = std.Io.Dir.path.basename(x.name), .detail = "crash dump", .command = "detach", .string = x.name });
            continue;
        }
        const id = try arena.print("{d}", .{x.os_id});
        try out.append(arena, .{ .name = std.Io.Dir.path.basename(x.name), .detail = id, .command = "detach", .string = id });
    }
    return out.items;
}

/// The lister's rows of the processes that run: each one's name, its ID
/// the detail, choosing it attaching to it. The system's idle process has
/// no ID to attach to; what the engine debugs, and RIPTIDE itself, it does
/// not attach to.
pub fn items(fr: *Frame, arena: Allocator) Allocator.Error![]const Item {
    const adapter = dap_link.inUse(fr);
    const own = std.os.windows.GetCurrentProcessId();
    const list = if (adapter) fr.debugger.entities else try debugged(fr, arena);
    var it: ProcessIter = .init();
    defer it.deinit();
    var out: std.ArrayList(Item) = .empty;
    while (try it.next(arena)) |p| {
        if (p.pid == 0 or (!adapter and p.pid == own)) continue;
        const has = for (list) |x| {
            if (x.schema == .process and x.os_id == p.pid) break true;
        } else false;
        if (has) continue;
        const id = try arena.print("{d}", .{p.pid});
        try out.append(arena, .{ .name = p.name, .detail = id, .command = "attach", .string = id });
    }
    return out.items;
}
