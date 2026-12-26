//! The titles of entity and settings rows, as text: a thread's name with
//! its process where there are several and the functions of its call stack,
//! a process's name and ID, a module's file and how its debug info stands;
//! a breakpoint's label, place, condition, state and hits; a target's
//! label, program and arguments; a file path map's folders.
//! Ported from the RAD Debugger's `src/raddbg/raddbg_widgets.c`
//! (`rd_title_fstrs_from_ctrl_entity`, `rd_title_fstrs_from_cfg`) and
//! `rd_name_from_ctrl_entity` (`src/raddbg/raddbg_core.c`), commit d33d0a49
//! of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools, as text
//! and, apart, the icons before it, without their colors, and the one
//! after a module's.

const std = @import("std");
const Evaluator = @import("Evaluator.zig");
const project = @import("../../project/__root__.zig");
const snapshot = @import("snapshot.zig");
const ui = @import("../../ui/__root__.zig");

const Allocator = std.mem.Allocator;
const Entity = snapshot.Entity;
const Cfg = snapshot.Cfg;
const basename = std.Io.Dir.path.basename;

/// An icon before a title, drawn weak, plain, or in the "bad" color.
pub const Icon = struct {
    kind: ui.icons.Kind,
    style: enum { weak, plain, bad } = .weak,
};

/// `rd_name_from_ctrl_entity`.
pub fn entityName(e: *const Entity) []const u8 {
    const s = if (e.name.len == 0) "unnamed" else e.name;
    return switch (e.schema) {
        .module, .process => basename(s),
        else => s,
    };
}

/// `d_entity_tree_is_frozen`: a thread frozen, a process whose threads all
/// are.
pub fn isFrozen(list: []const Entity, e: *const Entity) bool {
    return switch (e.schema) {
        .thread => e.frozen,
        .process => {
            var any = false;
            for (list) |t| {
                if (t.schema != .thread or !t.process.eql(e.handle)) continue;
                if (!t.frozen) return false;
                any = true;
            }
            return any;
        },
        else => false,
    };
}

/// The icons of `rd_title_fstrs_from_ctrl_entity`: its kind's, a lock
/// where it is frozen, an arrow where it is the selected thread.
pub fn entityIcons(a: Allocator, ev: ?*const Evaluator, e: *const Entity) Allocator.Error![]const Icon {
    const list = if (ev) |v| v.entities else &.{};
    var out: std.ArrayList(Icon) = .empty;
    const kind: ?ui.icons.Kind = switch (e.schema) {
        .process => .threads,
        .thread => .thread,
        .module => .module,
        else => null,
    };
    if (kind) |k| try out.append(a, .{ .kind = k });
    if (e.schema != .module and isFrozen(list, e)) try out.append(a, .{ .kind = .locked, .style = .bad });
    if (e.schema == .thread) if (ev) |v| if (e.handle.eql(v.input.thread)) {
        try out.append(a, .{ .kind = .right_arrow, .style = .plain });
    };
    return out.items;
}

/// The icon after a title, in the background color of its tag.
pub const After = struct { kind: ui.icons.Kind, tag: []const u8 };

/// The icon after a module's title: a circle while its debug info loads,
/// a cross where there is none, a check where it is loaded.
pub fn entityAfter(e: *const Entity) ?After {
    if (e.schema != .module) return null;
    return switch (e.dbg_state) {
        .loading => .{ .kind = .circle_filled, .tag = "pop" },
        .closed, .missing => .{ .kind = .x, .tag = "bad_pop" },
        .loaded => .{ .kind = .check, .tag = "good_pop" },
    };
}

/// `rd_title_fstrs_from_ctrl_entity` with its extras, as text.
pub fn entityPlain(a: Allocator, ev: ?*Evaluator, e: *const Entity) Allocator.Error![]const u8 {
    const list = if (ev) |v| v.entities else &.{};
    var out: std.ArrayList(u8) = .empty;
    if (e.schema == .thread or e.schema == .module) {
        var processes: usize = 0;
        for (list) |x| processes += @intFromBool(x.schema == .process);
        if (processes > 1) if (snapshot.entityOf(list, e.process)) |p| {
            try out.appendSlice(a, entityName(p));
            // a debug adapter gives none for what it launched
            if (p.os_id != 0) try out.print(a, " (PID: {d})", .{p.os_id});
            try out.appendSlice(a, " / ");
        };
    }
    try out.appendSlice(a, entityName(e));
    if (e.schema == .process and e.os_id != 0) try out.print(a, "  (PID: {d})", .{e.os_id});
    if (e.schema == .thread) if (ev) |v| try callStackExtras(a, &out, list, e, try v.stackOf(e.handle, e.process));
    if (e.schema == .module) try debugInfoExtras(a, &out, e);
    return out.items;
}

/// A module's debug info state; its file's name where that is not the
/// module's own.
fn debugInfoExtras(a: Allocator, out: *std.ArrayList(u8), m: *const Entity) Allocator.Error!void {
    switch (m.dbg_state) {
        .loading => try out.appendSlice(a, "  Loading debug info"),
        .closed, .missing => try out.appendSlice(a, "  Debug info not found"),
        .loaded => if (!std.mem.eql(u8, m.dbg_path, m.name)) try out.print(a, "  {s}", .{basename(m.dbg_path)}),
    }
}

/// A thread's call stack's functions, outermost first, from the first in
/// its process's first module, ten at most.
fn callStackExtras(a: Allocator, out: *std.ArrayList(u8), list: []const Entity, thread: *const Entity, stack: []const Evaluator.Frame) Allocator.Error!void {
    const first_module = for (list) |*m| {
        if (m.schema == .module and m.process.eql(thread.process)) break m;
    } else null;
    if (stack.len == 0) return;
    try out.append(a, ' ');
    const limit = 10;
    var in_main = false;
    var known = false;
    var pushed: usize = 0;
    var idx: usize = 0;
    while (idx < stack.len and pushed < limit) : (idx += 1) {
        const f = stack[stack.len - 1 - idx];
        if (f.inline_depth != 0) continue;
        const module = for (list) |*m| {
            if (m.schema == .module and m.process.eql(thread.process) and m.vaddr_range[0] <= f.ip and f.ip < m.vaddr_range[1]) break m;
        } else null;
        if (!in_main and (module == null or module != first_module)) continue;
        in_main = true;
        var name = f.procedure;
        if (name.len == 0 and known) name = "???";
        if (name.len == 0) continue;
        known = true;
        pushed += 1;
        try out.appendSlice(a, name);
        if (idx + 1 < stack.len) {
            try out.appendSlice(a, " > ");
            if (pushed + 1 == limit) try out.appendSlice(a, "...");
        }
    }
}

/// `rd_disabled_from_cfg`.
pub fn disabled(c: *const Cfg) bool {
    return !c.enabled;
}

/// The icons of `rd_title_fstrs_from_cfg`: an arrow where it is the
/// breakpoint the last stop was at (`stop_breakpoint`, by its number from
/// 1), and its kind's.
pub fn cfgIcons(a: Allocator, c: *const Cfg, stop_breakpoint: u64) Allocator.Error![]const Icon {
    var out: std.ArrayList(Icon) = .empty;
    if (c.schema == .breakpoint and stop_breakpoint == c.index + 1) try out.append(a, .{ .kind = .right_arrow });
    switch (c.schema) {
        .breakpoint => try out.append(a, .{ .kind = .circle_filled }),
        .target => try out.append(a, .{ .kind = .target }),
        .file_path_map => try out.append(a, .{ .kind = .file_outline }),
        else => {},
    }
    return out.items;
}

/// `rd_title_fstrs_from_cfg` without its icons and extras, as text.
pub fn cfgPlain(a: Allocator, c: *const Cfg) Allocator.Error![]const u8 {
    var parts: std.ArrayList([]const u8) = .empty;
    const label = c.value("label");
    if (label.len != 0) try parts.append(a, label);
    switch (c.schema) {
        .breakpoint => {
            const loc = project.debugging.parseLocation(c.value("source_location"));
            if (loc.file.len != 0) try parts.append(a, try a.print("{s}:{d}:{d}", .{ basename(loc.file), loc.line, loc.column }));
            const addr = c.value("address_location");
            if (addr.len != 0) try parts.append(a, addr);
            const module = c.value("module");
            if (module.len != 0) try parts.append(a, try a.print("{s} of {s}", .{ if (c.value("module_unload").len != 0) "unload" else "load", module }));
            const on = [_][2][]const u8{ .{ "break_on_write", "on write" }, .{ "break_on_read", "on read" }, .{ "break_on_execute", "on execute" } };
            for (on) |f| if (c.value(f[0]).len != 0) try parts.append(a, f[1]);
            const cond = c.value("condition");
            if (cond.len != 0) try parts.append(a, try a.print("if {s}", .{cond}));
            const ignored = c.value("ignore_hits");
            if (ignored.len != 0) try parts.append(a, try a.print("after {s}", .{ignored}));
            const log = c.value("log_message");
            if (log.len != 0) try parts.append(a, try a.print("says {s}", .{log}));
        },
        .target => {
            const exe = c.value("executable");
            if (exe.len != 0) try parts.append(a, basename(exe));
            const args = c.value("arguments");
            if (args.len != 0) try parts.append(a, args);
        },
        .file_path_map => {
            const source = c.value("source");
            const dest = c.value("dest");
            try parts.append(a, if (source.len != 0) source else "(source path)");
            try parts.append(a, "\u{2192}");
            try parts.append(a, if (dest.len != 0) dest else "(destination path)");
            if (c.of_project) try parts.append(a, "(Project)");
        },
        else => {},
    }
    if (disabled(c)) try parts.append(a, "(Disabled)");
    if (c.elsewhere) try parts.append(a, "(No code; its file may be one in another folder)");
    if (c.hit_count != 0) try parts.append(a, try a.print("({d} hit{s})", .{ c.hit_count, if (c.hit_count == 1) "" else "s" }));
    return std.mem.join(a, "  ", parts.items);
}
