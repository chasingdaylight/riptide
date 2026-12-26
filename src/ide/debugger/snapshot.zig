//! What the entity and settings collections list, copied once a frame:
//! the engine's processes, threads and modules (the reference's control
//! entities), and the project's breakpoints and targets and the file path
//! maps (its configuration trees), with their spaces of evaluation
//! (`RD_EvalSpaceKind_MetaCtrlEntity`,
//! `RD_EvalSpaceKind_MetaCfg`, `rd_eval_space_from_ctrl_entity` and
//! `rd_eval_space_from_cfg` of `src/raddbg/raddbg_core.c`, commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools).

const std = @import("std");
const debug = @import("../../debug/__root__.zig");
const eval = @import("../../debug/eval/__root__.zig");
const project = @import("../../project/__root__.zig");
const path_map_commands = @import("path_map_commands.zig");
const schemas = @import("schemas.zig");

const Allocator = std.mem.Allocator;
const core = eval.core;
const Handle = debug.engine.Handle;
const Schema = schemas.Schema;

/// A process, thread or module.
pub const Entity = struct {
    schema: Schema,
    handle: Handle,
    /// The process it is in; a process's own.
    process: Handle = .zero,
    os_id: u64 = 0,
    name: []const u8 = "",
    dbg_path: []const u8 = "",
    vaddr_range: [2]u64 = .{ 0, 0 },
    frozen: bool = false,
    /// A module's debug info, as far as it has come.
    dbg_state: debug.info.DebugInfo.LoadState = .closed,
};

/// A breakpoint or target of the project, by its index there, or a file
/// path map, by its index among the user's and then the project's.
pub const Cfg = struct {
    schema: Schema,
    index: usize,
    /// The text of each member, by number from 1; empty where not text.
    values: []const []const u8,
    enabled: bool,
    hit_count: u64 = 0,
    /// A breakpoint without code, whose file may be one in another folder
    /// (`path_map_commands.offered`).
    elsewhere: bool = false,
    /// A file path map of the project's file, not the user's.
    of_project: bool = false,

    pub fn value(c: *const Cfg, name: []const u8) []const u8 {
        const n = schemas.num(c.schema, name);
        return if (n == 0) "" else c.values[@intCast(n - 1)];
    }
};

/// The store's processes and, after each, its threads and modules, in `a`.
pub fn entitiesOf(a: Allocator, store: *const debug.engine.entities.Store) Allocator.Error![]Entity {
    var out: std.ArrayList(Entity) = .empty;
    var it = store.root.first;
    while (it) |p| : (it = p.next) {
        if (p.kind != .process) continue;
        try out.append(a, .{ .schema = .process, .handle = p.handle, .process = p.handle, .os_id = p.os_id, .name = try a.dupe(u8, p.string) });
        var c = p.first;
        while (c) |e| : (c = e.next) {
            const s: Schema = switch (e.kind) {
                .thread => .thread,
                .module => .module,
                else => continue,
            };
            const dbg = if (e.childFromKind(.debug_info_path)) |d| d.string else "";
            try out.append(a, .{
                .schema = s,
                .handle = e.handle,
                .process = p.handle,
                .os_id = e.os_id,
                .name = try a.dupe(u8, e.string),
                .dbg_path = try a.dupe(u8, dbg),
                .vaddr_range = .{ e.vaddr_range.min, e.vaddr_range.max },
                .frozen = e.is_frozen,
            });
        }
    }
    return out.items;
}

/// The settings entries the collections list.
pub const Entries = struct {
    breakpoints: []const project.debugging.Breakpoint = &.{},
    targets: []const project.debugging.Target = &.{},
    user_path_maps: []const project.path_maps.PathMap = &.{},
    project_path_maps: []const project.path_maps.PathMap = &.{},
};

/// The breakpoints, the targets and then the file path maps, in `a`.
pub fn cfgsOf(a: Allocator, entries: Entries) Allocator.Error![]const Cfg {
    var out: std.ArrayList(Cfg) = .empty;
    for (entries.breakpoints, 0..) |*b, i| {
        const loc = if (b.file.len != 0 and b.line != 0) try a.print("{s}:{d}:{d}", .{ b.file, b.line, b.column }) else "";
        try out.append(a, .{ .schema = .breakpoint, .index = i, .enabled = b.enabled, .hit_count = b.hit_count, .elsewhere = path_map_commands.offered(b).len != 0, .values = try texts(a, .breakpoint, &.{
            .{ "label", b.label },
            .{ "condition", b.condition },
            .{ "ignore_hits", if (b.ignore_hits != 0) try a.print("{d}", .{b.ignore_hits}) else "" },
            .{ "log_message", b.log_message },
            .{ "source_location", loc },
            .{ "address_location", b.address },
            .{ "address_range_size", if (b.address_range_size != 0) try a.print("{d}", .{b.address_range_size}) else "" },
            .{ "break_on_write", if (b.break_on_write) "1" else "" },
            .{ "break_on_read", if (b.break_on_read) "1" else "" },
            .{ "break_on_execute", if (b.break_on_execute) "1" else "" },
            .{ "module", b.module },
            .{ "module_unload", if (b.module_unload) "1" else "" },
        }) });
    }
    for (entries.targets, 0..) |t, i| {
        try out.append(a, .{ .schema = .target, .index = i, .enabled = t.enabled, .values = try texts(a, .target, &.{
            .{ "label", t.label },
            .{ "executable", t.executable },
            .{ "arguments", t.arguments },
            .{ "working_directory", t.working_directory },
            .{ "entry_point", t.entry_point },
            .{ "console", @tagName(t.console) },
            .{ "stdin_path", t.stdin_path },
            .{ "launch_arguments", t.launch_arguments },
            .{ "environment", try project.environment.text(a, t.environment) },
            .{ "debug_subprocesses", if (t.debug_subprocesses) "1" else "" },
            .{ "gdb", t.gdb },
            .{ "load_offset", if (t.load_offset != 0) try a.print("0x{x}", .{t.load_offset}) else "" },
        }) });
    }
    const users = entries.user_path_maps.len;
    for (try std.mem.concat(a, project.path_maps.PathMap, &.{ entries.user_path_maps, entries.project_path_maps }), 0..) |m, i| {
        try out.append(a, .{ .schema = .file_path_map, .index = i, .enabled = true, .of_project = i >= users, .values = try texts(a, .file_path_map, &.{
            .{ "source", m.source },
            .{ "dest", m.dest },
        }) });
    }
    return out.items;
}

fn texts(a: Allocator, s: Schema, pairs: []const struct { []const u8, []const u8 }) Allocator.Error![]const []const u8 {
    const out = try a.alloc([]const u8, schemas.members(s).len);
    @memset(out, "");
    for (pairs) |p| {
        const n = schemas.num(s, p[0]);
        if (n != 0) out[@intCast(n - 1)] = try a.dupe(u8, p[1]);
    }
    return out;
}

/// The entity of `h`.
pub fn entityOf(list: []const Entity, h: Handle) ?*const Entity {
    for (list) |*e| if (e.handle.eql(h)) return e;
    return null;
}

/// The settings entry `index` of `s`.
pub fn cfgOf(list: []const Cfg, s: Schema, index: usize) ?*const Cfg {
    for (list) |*c| if (c.schema == s and c.index == index) return c;
    return null;
}

/// The space of an entity's member `member` (0 for the entity itself);
/// `kind` is the meta space's kind.
pub fn entitySpace(kind: u64, h: Handle, member: u64) core.Space {
    return .{ .kind = kind, .u64s = .{ @as(u64, h.gen) << 32 | h.index, 0, member } };
}

pub fn handleOfSpace(space: core.Space) Handle {
    return .{ .index = @truncate(space.u64s[0]), .gen = @truncate(space.u64s[0] >> 32) };
}

/// The space of settings entry `index` of `s`, member `member` (0 for the
/// entry itself).
pub fn cfgSpace(kind: u64, s: Schema, index: usize, member: u64) core.Space {
    return .{ .kind = kind, .u64s = .{ @as(u64, @backingInt(s)) << 32 | (index + 1), member, 0 } };
}

/// The space an IR tree evaluates in, as the reference's irext hooks find
/// it: the tree run.
pub fn spaceOfTree(c: *eval.Ctx, root: *const core.IrNode) core.Error!core.Space {
    var scratch: std.heap.ArenaAllocator = .init(c.gpa);
    defer scratch.deinit();
    const ops = try eval.ir.lower.fromIrtree(c, scratch.allocator(), root);
    const bytecode = try eval.ir.lower.bytecodeFromOplist(scratch.allocator(), &ops);
    return (try eval.interpret.interpret(c, bytecode)).space;
}

pub const CfgRef = struct { schema: Schema, index: usize };

/// The settings entry a meta settings space is of.
pub fn cfgOfSpace(space: core.Space) ?CfgRef {
    const n = space.u64s[0] & 0xffff_ffff;
    if (n == 0) return null;
    const tag = space.u64s[0] >> 32;
    if (tag >= @typeInfo(Schema).@"enum".field_names.len) return null;
    return .{ .schema = @fromBackingInt(@intCast(tag)), .index = @intCast(n - 1) };
}
