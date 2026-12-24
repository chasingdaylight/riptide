//! The commands `attach`, which asks for a process that runs, and
//! `detach`, which lets the debuggee go on by itself (#552), through a
//! debug adapter: the engine's own come later (#603). The commands are
//! the RAD Debugger's (`src/dbg_engine/dbg_engine.mdesk`), and the list of
//! processes its `unattached_processes` (`src/raddbg/raddbg_eval.c`),
//! commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games
//! Tools.

const std = @import("std");
const ProcessIter = @import("rstd").demon.Demon.ProcessIter;
const ui = @import("../../ui/__root__.zig");
const dap_link = @import("dap_link.zig");
const Frame = @import("../Frame.zig");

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

/// Attach where a debug adapter is set and debugs nothing yet, as one
/// debugs one program; Detach where it can let the debuggee go.
pub fn status(fr: *const Frame, kind: Kind) Status {
    return .{ .enabled = switch (kind) {
        .attach => dap_link.inUse(fr) and fr.debugger.dap.session == null,
        .detach => dap_link.canDetach(fr),
    } };
}

/// Runs `kind`: Attach to the process whose ID `regs.string` is, or with
/// none given asks for one.
pub fn run(fr: *Frame, kind: Kind, regs: ui.commands.Regs, arena: Allocator) Allocator.Error!void {
    if (!status(fr, kind).enabled) return fr.setStatus(switch (kind) {
        .attach => "Attach goes through a debug adapter that debugs nothing yet",
        .detach => "Nothing that can be detached is debugged",
    });
    switch (kind) {
        .detach => try dap_link.detach(fr),
        .attach => {
            const pid = std.fmt.parseInt(u32, std.mem.trim(u8, regs.string, " \t"), 10) catch {
                fr.lister.openItems(processes_tag, regs.ui_key);
                fr.panel_frame.menu_bar.leave();
                return;
            };
            try dap_link.attach(fr, arena, pid, try nameOf(arena, pid));
        },
    }
}

/// The name of the program process `pid` runs; empty where not known.
fn nameOf(arena: Allocator, pid: u32) Allocator.Error![]const u8 {
    var it: ProcessIter = .init();
    defer it.deinit();
    while (try it.next(arena)) |p| if (p.pid == pid) return p.name;
    return "";
}

/// The lister's rows of the processes that run: each one's name, its ID
/// the detail, choosing it attaching to it. The system's idle process has
/// no ID to attach to.
pub fn items(arena: Allocator) Allocator.Error![]const Item {
    var it: ProcessIter = .init();
    defer it.deinit();
    var out: std.ArrayList(Item) = .empty;
    while (try it.next(arena)) |p| {
        if (p.pid == 0) continue;
        const id = try arena.print("{d}", .{p.pid});
        try out.append(arena, .{ .name = p.name, .detail = id, .command = "attach", .string = id });
    }
    return out.items;
}
