//! The commands on the project's targets (#331): `add_target`, which takes
//! a program's path in a query, and `select_target`, `enable_target`,
//! `disable_target` and `remove_target`, which take a target from a list,
//! and write the project's settings; `launch_and_run` and
//! `launch_and_step_into`, which start the one taken, enabled or not. And,
//! where the project has a `build.zig` and no target, a target made from
//! what its install step put in `zig-out/bin`. The commands are the RAD
//! Debugger's
//! (`src/raddbg/raddbg.mdesk`, `RD_CmdKind_AddTarget` and the `Cfg`
//! commands of `rd_frame`, `src/raddbg/raddbg_core.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const project_mod = @import("../../project/__root__.zig");
const ui = @import("../../ui/__root__.zig");
const Frame = @import("../Frame.zig");
const commands = @import("commands.zig");
const Debugger = @import("Debugger.zig");
const watch_views = @import("watch/views.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Item = ui.commands.Item;
const Spec = ui.commands.Spec;
const Status = ui.commands.Availability.Status;
const debugging = project_mod.debugging;

pub const Kind = enum { add_target, select_target, enable_target, disable_target, remove_target, launch_and_run, launch_and_step_into };

pub const specs = [_]Spec{
    .{ .name = "add_target", .display_name = "Add Target", .icon = .target, .description = "Adds a new target.", .search_tags = "application,executable,debug" },
    .{ .name = "select_target", .display_name = "Select Target", .icon = .target, .description = "Selects a target." },
    .{ .name = "enable_target", .display_name = "Enable Target", .icon = .check_filled, .description = "Enables a target, in addition to all targets currently enabled." },
    .{ .name = "disable_target", .display_name = "Disable Target", .icon = .check_hollow, .description = "Disables a target." },
    .{ .name = "remove_target", .display_name = "Remove Target", .icon = .trash, .description = "Removes a target.", .search_tags = "delete" },
    .{ .name = "launch_and_run", .display_name = "Launch And Run", .icon = .play, .description = "Starts debugging a new instance of a target, then runs.", .search_tags = "launch,start,run,target" },
    .{ .name = "launch_and_step_into", .display_name = "Launch And Step Into", .icon = .play_step_forward, .description = "Starts debugging a new instance of a target, then stops at the program's entry point.", .search_tags = "launch,start,step,target" },
};

comptime {
    for (specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

/// The start of the lister's tags for the project's targets, the command
/// that runs on the one chosen after it.
pub const tag_prefix = "targets:";

fn listTag(kind: Kind) []const u8 {
    return switch (kind) {
        .add_target => "",
        .select_target => tag_prefix ++ "select_target",
        .enable_target => tag_prefix ++ "enable_target",
        .disable_target => tag_prefix ++ "disable_target",
        .remove_target => tag_prefix ++ "remove_target",
        .launch_and_run => tag_prefix ++ "launch_and_run",
        .launch_and_step_into => tag_prefix ++ "launch_and_step_into",
    };
}

/// Whether `kind` can run now: the ones on a target where there is one.
pub fn status(fr: *Frame, kind: Kind) Status {
    if (kind == .add_target) return .{ .enabled = true };
    // an adapter debugs one program
    if ((kind == .launch_and_run or kind == .launch_and_step_into) and fr.debugger.dap.session != null) return .{ .enabled = false };
    const p = if (fr.projects.current) |*p| p else return .{ .enabled = false };
    return .{ .enabled = p.settings.debugging.targets.items.len != 0 };
}

/// Runs `kind`: on the target `regs.string` names (its number, from 1), or
/// with none named, asks for one; `add_target` on the program
/// `regs.string`, or asks for its path.
pub fn run(fr: *Frame, kind: Kind, regs: ui.commands.Regs, arena: Allocator) Allocator.Error!void {
    const io = fr.io orelse return;
    if (kind == .add_target) {
        if (regs.string.len == 0) return watch_views.openQuery(fr, regs.tab, .add_target);
        return add(fr, io, arena, regs.string);
    }
    const n = std.fmt.parseInt(usize, regs.string, 10) catch 0;
    if (n == 0) {
        fr.lister.openItems(listTag(kind), regs.ui_key);
        fr.panel_frame.menu_bar.leave();
        return;
    }
    const p = try fr.projects.get(io);
    const d = &p.settings.debugging;
    if (n > d.targets.items.len) return;
    const i = n - 1;
    const kept = switch (kind) {
        .add_target => unreachable,
        .launch_and_run, .launch_and_step_into => return commands.launchOnly(fr, i, kind == .launch_and_step_into, arena),
        .select_target => blk: {
            for (0..d.targets.items.len) |j| d.setEnabled(.target, j, j == i);
            break :blk p.saveSettings(io);
        },
        .enable_target => p.setEntryEnabled(io, .target, i, true),
        .disable_target => p.setEntryEnabled(io, .target, i, false),
        .remove_target => p.removeEntry(io, .target, i),
    };
    kept catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CannotWrite => fr.setStatus("The change is kept until the project's settings can be written"),
    };
    fr.debugger.tables.evaluator.invalidate();
}

/// `add_target` of `path`, taken from the working folder where relative.
fn add(fr: *Frame, io: Io, arena: Allocator, path: []const u8) Allocator.Error!void {
    const full = try fr.projects.absolute(arena, io, std.mem.trim(u8, path, " \t\""));
    const p = try fr.projects.get(io);
    p.addTarget(io, full) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CannotWrite => return fr.setStatus("The target is kept until the project's settings can be written"),
    };
    fr.debugger.tables.evaluator.invalidate();
    fr.setStatus(try arena.print("Target {s} added and selected", .{Io.Dir.path.basename(full)}));
}

/// The lister's rows of the targets for the tag `tag`: each one's name,
/// its state, program and arguments the detail, choosing it running the
/// tag's command on it.
pub fn items(fr: *Frame, arena: Allocator, tag: []const u8) Allocator.Error![]const Item {
    if (!std.mem.startsWith(u8, tag, tag_prefix)) return &.{};
    const command = tag[tag_prefix.len..];
    const p = if (fr.projects.current) |*p| p else return &.{};
    var out: std.ArrayList(Item) = .empty;
    for (p.settings.debugging.targets.items, 1..) |t, n| {
        const name = if (t.label.len != 0) t.label else Io.Dir.path.basename(t.executable);
        const detail = try arena.print("{s}{s}{s}", .{ if (t.enabled) "enabled; " else "", t.executable, if (t.arguments.len != 0) try arena.print(" {s}", .{t.arguments}) else "" });
        try out.append(arena, .{ .name = name, .detail = detail, .command = command, .string = try arena.print("{d}", .{n}) });
    }
    return out.items;
}

/// Where the project has a `build.zig` and nothing to launch, a target made
/// from the program its install step put in `zig-out/bin`, where there is
/// one alone; whether one was made.
pub fn fromInstall(fr: *Frame, arena: Allocator) Allocator.Error!bool {
    const io = fr.io orelse return false;
    const p = try fr.projects.get(io);
    if (Debugger.launchable(p.settings.debugging.targets.items).len != 0 or !p.hasBuild(io)) return false;
    const bin = try Io.Dir.path.join(arena, &.{ p.root, "zig-out", "bin" });
    var dir = Io.Dir.cwd().openDir(io, bin, .{ .iterate = true }) catch return false;
    defer dir.close(io);
    var found: ?[]const u8 = null;
    var it = dir.iterate();
    while (it.next(io) catch null) |e| {
        if (e.kind != .file or !std.ascii.endsWithIgnoreCase(e.name, ".exe")) continue;
        // more than one: which is not known
        if (found != null) return false;
        found = try arena.dupe(u8, e.name);
    }
    const name = found orelse return false;
    try add(fr, io, arena, try Io.Dir.path.join(arena, &.{ bin, name }));
    return true;
}
