//! The commands on the project's breakpoints as a list (#361):
//! `add_breakpoint`, which takes a place in a query, and
//! `clear_breakpoints`; the one at the cursor is `commands.zig`'s. After
//! the RAD Debugger's (`src/dbg_engine/dbg_engine.mdesk`), commit d33d0a49
//! of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const project_mod = @import("../../project/__root__.zig");
const ui = @import("../../ui/__root__.zig");
const Frame = @import("../Frame.zig");
const watch_views = @import("watch/views.zig");

const Allocator = std.mem.Allocator;
const Spec = ui.commands.Spec;
const Status = ui.commands.Availability.Status;
const SaveError = project_mod.Project.SaveError;
const debugging = project_mod.debugging;

pub const Kind = enum { add_breakpoint, clear_breakpoints };

pub const specs = [_]Spec{
    .{ .name = "add_breakpoint", .display_name = "Add Breakpoint", .icon = .circle_filled, .description = "Places a breakpoint at a given location (file path and line number, address, or symbol name), or, as module:NAME, where a module is loaded." },
    .{ .name = "clear_breakpoints", .display_name = "Clear Breakpoints", .icon = .trash, .description = "Removes all breakpoints.", .search_tags = "delete,remove" },
};

comptime {
    for (specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

pub fn status(fr: *const Frame, kind: Kind) Status {
    if (kind == .add_breakpoint) return .{ .enabled = true };
    const p = if (fr.projects.current) |*p| p else return .{ .enabled = false };
    return .{ .enabled = p.settings.debugging.breakpoints.items.len != 0 };
}

/// Runs `kind`: Add Breakpoint at `regs.string`, a `PATH:LINE`, an address,
/// a function's name or `module:` and a module's (#871), or asks for one.
pub fn run(fr: *Frame, kind: Kind, regs: ui.commands.Regs, arena: Allocator) Allocator.Error!void {
    const io = fr.io orelse return;
    const where = std.mem.trim(u8, regs.string, " \t\"");
    if (kind == .add_breakpoint and where.len == 0) return watch_views.openQuery(fr, regs.tab, .add_breakpoint);
    const p = try fr.projects.get(io);
    const kept = switch (kind) {
        .add_breakpoint => blk: {
            if (std.mem.startsWith(u8, where, "module:")) {
                const name = std.mem.trim(u8, where["module:".len..], " \t\"");
                if (name.len == 0) return fr.setStatus("module: and the name of a DLL is needed, as module:name*.dll");
                const put = p.addModuleBreakpoint(io, name) catch |err| break :blk @as(SaveError!void, err);
                fr.setStatus(if (put) try arena.print("Breakpoint at the load of {s}", .{name}) else "A breakpoint is there already");
                break :blk @as(SaveError!void, {});
            }
            const loc = debugging.parseLocation(where);
            const at_line = loc.file.len != 0 and loc.line != 0;
            const file = if (at_line) try fr.projects.absolute(arena, io, loc.file) else "";
            if (at_line) {
                if (try p.settings.debugging.findLine(arena, p.root, try debugging.relative(arena, p.root, file), loc.line) != null) return fr.setStatus("A breakpoint is there already");
            } else for (p.settings.debugging.breakpoints.items) |b| {
                if (std.mem.eql(u8, b.address, where)) return fr.setStatus("A breakpoint is there already");
            }
            const put = if (at_line) p.toggleBreakpoint(io, file, loc.line, @max(1, loc.column)) else p.toggleAddressBreakpoint(io, where);
            _ = put catch |err| break :blk @as(SaveError!void, err);
            fr.setStatus(try arena.print("Breakpoint at {s}", .{where}));
            break :blk @as(SaveError!void, {});
        },
        .clear_breakpoints => p.clearBreakpoints(io),
    };
    kept catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CannotWrite => fr.setStatus("The change is kept until the project's settings can be written"),
    };
    fr.debugger.tables.evaluator.invalidate();
}
