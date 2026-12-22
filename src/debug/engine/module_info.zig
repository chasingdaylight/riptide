//! What the engine keeps of each loaded module's image: its entry point,
//! its PE x64 unwind data read from the process, and the debug info it
//! names. Ported from the RAD Debugger's `dbg_engine/dbg_engine_ctrl.c`
//! ("Module Image Info Cache", `d_module_info_store`, `d_info_from_module`)
//! at d33d0a49 (MIT; Epic Games Tools); a mutex guards a map rather than
//! striped slots, and a reader gets a copy.
// cspell:ignore pdatas voff

const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Handle = types.Handle;

/// `D_ModuleInfo`, without the RAD Debugger's own `raddbg` data.
pub const Info = struct {
    entry_point_voff: u64 = 0,
    /// The image's `.pdata` entries, read from the process when it loaded.
    pdatas: []const u8 = "",
    local_debug_info_path: []const u8 = "",
    dbg_name: []const u8 = "",
    dbg_guid: [16]u8 = @splat(0),
    dbg_age: u64 = 0,

    fn clone(i: Info, a: Allocator) Allocator.Error!Info {
        var r = i;
        r.pdatas = try a.dupe(u8, i.pdatas);
        r.local_debug_info_path = try a.dupe(u8, i.local_debug_info_path);
        r.dbg_name = try a.dupe(u8, i.dbg_name);
        return r;
    }

    fn free(i: Info, a: Allocator) void {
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

    /// `d_info_from_module`: a copy in `arena`, empty for an unknown module.
    pub fn get(c: *Cache, arena: Allocator, module: Handle) Allocator.Error!Info {
        c.mutex.lockUncancelable(c.io);
        defer c.mutex.unlock(c.io);
        const info = c.map.get(module) orelse return .{};
        return info.clone(arena);
    }

    /// `d_entry_point_voff_from_module`.
    pub fn entryPointVoff(c: *Cache, module: Handle) u64 {
        c.mutex.lockUncancelable(c.io);
        defer c.mutex.unlock(c.io);
        const info = c.map.get(module) orelse return 0;
        return info.entry_point_voff;
    }
};
