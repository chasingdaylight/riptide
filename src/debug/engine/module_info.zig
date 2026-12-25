//! What the engine keeps of each loaded module's image: its entry point,
//! its PE x64 unwind data read from the process, and the debug info it
//! names. Ported from the RAD Debugger's `dbg_engine/dbg_engine_ctrl.c`
//! ("Module Image Info Cache", `d_module_info_store`, `d_info_from_module`)
//! at d33d0a49 (MIT; Epic Games Tools); a mutex guards a map rather than
//! striped slots, and a reader gets a copy.

const std = @import("std");
const rstd = @import("rstd");
const export_names = @import("export_names.zig");
const types = @import("types.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Handle = types.Handle;
const Namer = @import("../namer.zig").Namer;

/// `D_ModuleInfo`, without the RAD Debugger's own `raddbg` data.
pub const Info = struct {
    entry_point_voff: u64 = 0,
    /// The image's `.pdata` entries, read from the process when it loaded.
    pdatas: []const u8 = "",
    local_debug_info_path: []const u8 = "",
    dbg_name: []const u8 = "",
    dbg_guid: [16]u8 = @splat(0),
    dbg_age: u64 = 0,
    /// The image's size, and what it exports, by offset (#697).
    size: u64 = 0,
    exports: []const export_names.Export = &.{},

    fn clone(i: Info, a: Allocator) Allocator.Error!Info {
        var r = i;
        r.pdatas = try a.dupe(u8, i.pdatas);
        r.local_debug_info_path = try a.dupe(u8, i.local_debug_info_path);
        r.dbg_name = try a.dupe(u8, i.dbg_name);
        const exports = try a.alloc(export_names.Export, i.exports.len);
        for (exports, i.exports) |*o, e| o.* = .{ .voff = e.voff, .name = try a.dupe(u8, e.name) };
        r.exports = exports;
        return r;
    }

    fn free(i: Info, a: Allocator) void {
        for (i.exports) |e| a.free(e.name);
        a.free(i.exports);
        a.free(i.pdatas);
        a.free(i.local_debug_info_path);
        a.free(i.dbg_name);
    }
};

/// `D_ModuleInfoCache`.
pub const Cache = struct {
    gpa: Allocator,
    io: Io,
    mutex: Io.Mutex = .init,
    map: std.AutoHashMapUnmanaged(Handle, Info) = .empty,

    pub fn init(gpa: Allocator, io: Io) Cache {
        return .{ .gpa = gpa, .io = io };
    }

    pub fn deinit(c: *Cache) void {
        var it = c.map.valueIterator();
        while (it.next()) |v| v.free(c.gpa);
        c.map.deinit(c.gpa);
    }

    /// `d_module_info_store`: a copy of `info` for `module`.
    pub fn store(c: *Cache, module: Handle, info: Info) Allocator.Error!void {
        const copy = try info.clone(c.gpa);
        errdefer copy.free(c.gpa);
        c.mutex.lockUncancelable(c.io);
        defer c.mutex.unlock(c.io);
        const gop = try c.map.getOrPut(c.gpa, module);
        if (gop.found_existing) gop.value_ptr.free(c.gpa);
        gop.value_ptr.* = copy;
    }

    /// `d_module_info_evict`.
    pub fn evict(c: *Cache, module: Handle) void {
        c.mutex.lockUncancelable(c.io);
        defer c.mutex.unlock(c.io);
        if (c.map.fetchRemove(module)) |kv| kv.value.free(c.gpa);
    }

    /// `d_info_from_module`: a copy in `arena` without the exports, empty for
    /// an unknown module.
    pub fn get(c: *Cache, arena: Allocator, module: Handle) Allocator.Error!Info {
        c.mutex.lockUncancelable(c.io);
        defer c.mutex.unlock(c.io);
        var info = c.map.get(module) orelse return .{};
        info.exports = &.{};
        return info.clone(arena);
    }

    /// What the exports of `module` say of its offset `voff`: `name`, or
    /// `name+0x1a3` past where it begins; null where they say nothing.
    pub fn exportName(c: *Cache, arena: Allocator, module: Handle, voff: u64) Allocator.Error!?[]const u8 {
        c.mutex.lockUncancelable(c.io);
        defer c.mutex.unlock(c.io);
        const info = c.map.getPtr(module) orelse return null;
        if (voff >= info.size) return null;
        const e = export_names.nearest(info.exports, info.pdatas, voff) orelse return null;
        return if (e.voff == voff) try arena.dupe(u8, e.name) else try arena.print("{s}+0x{x}", .{ e.name, voff - e.voff });
    }

    /// Where `module` has the export `name`.
    pub fn exportVoff(c: *Cache, module: Handle, name: []const u8) ?u64 {
        c.mutex.lockUncancelable(c.io);
        defer c.mutex.unlock(c.io);
        const info = c.map.getPtr(module) orelse return null;
        for (info.exports) |e| if (std.mem.eql(u8, e.name, name)) return e.voff;
        return null;
    }

    /// `exportName` for the evaluator and the disassembler.
    pub fn namer(c: *Cache, module: Handle) Namer {
        return .{ .ctx = c, .module = @as(u64, module.gen) << 32 | module.index, .func = &nameFrom };
    }

    fn nameFrom(ctx: *anyopaque, a: Allocator, module: u64, voff: u64) Allocator.Error!?[]const u8 {
        const c: *Cache = @ptrCast(@alignCast(ctx));
        return c.exportName(a, .{ .index = @truncate(module), .gen = @truncate(module >> 32) }, voff);
    }

    /// `d_entry_point_voff_from_module`.
    pub fn entryPointVoff(c: *Cache, module: Handle) u64 {
        c.mutex.lockUncancelable(c.io);
        defer c.mutex.unlock(c.io);
        const info = c.map.get(module) orelse return 0;
        return info.entry_point_voff;
    }
};
