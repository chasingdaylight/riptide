//! Disassemblies kept by what they are made from: the code's bytes and the
//! parameters, as the RAD Debugger's `dasm_info_from_hash_params` keys its
//! artifacts by the data's hash and `DASM_Params` (`disasm/disasm.c` at
//! d33d0a49; MIT, Epic Games Tools). The code of a view is a few
//! kilobytes, made on the caller's thread where the reference makes it on
//! a lane; one not looked up for `evict_after` calls of `endFrame` goes.
// cspell:ignore vaddr Wyhash dasm

const std = @import("std");
const text = @import("text.zig");

const Allocator = std.mem.Allocator;
const Cache = @This();

const Entry = struct {
    info: text.Info,
    touched: u64,
};

gpa: Allocator,
entries: std.AutoHashMapUnmanaged(u64, Entry) = .empty,
frame: u64 = 0,
evict_after: u64 = 120,

pub fn init(gpa: Allocator) Cache {
    return .{ .gpa = gpa };
}

pub fn deinit(c: *Cache) void {
    var it = c.entries.valueIterator();
    while (it.next()) |e| e.info.deinit(c.gpa);
    c.entries.deinit(c.gpa);
}

fn keyOf(data: []const u8, params: text.Params) u64 {
    var h: std.hash.Wyhash = .init(0);
    h.update(data);
    h.update(std.mem.asBytes(&params.vaddr));
    h.update(std.mem.asBytes(&params.arch));
    h.update(std.mem.asBytes(&params.style_flags));
    h.update(std.mem.asBytes(&params.syntax));
    h.update(std.mem.asBytes(&params.base_vaddr));
    const r: usize = if (params.rdi) |p| @intFromPtr(p) else 0;
    h.update(std.mem.asBytes(&r));
    return h.final();
}

/// The disassembly of `data` with `params`, made where it is not kept; a
/// stale one (a source line not loaded yet) is made again next time. It
/// lives until `endFrame` evicts it.
pub fn get(c: *Cache, data: []const u8, params: text.Params, sources: text.Sources) Allocator.Error!*const text.Info {
    const key = keyOf(data, params);
    const gop = try c.entries.getOrPut(c.gpa, key);
    var make = !gop.found_existing;
    if (gop.found_existing and gop.value_ptr.info.stale) {
        gop.value_ptr.info.deinit(c.gpa);
        make = true;
    }
    if (make) {
        gop.value_ptr.* = .{
            .info = text.fromCode(c.gpa, params, data, sources) catch |err| {
                c.entries.removeByPtr(gop.key_ptr);
                return err;
            },
            .touched = c.frame,
        };
    }
    gop.value_ptr.touched = c.frame;
    return &gop.value_ptr.info;
}

/// The end of a frame: the disassemblies not looked up for a while go.
pub fn endFrame(c: *Cache) void {
    c.frame += 1;
    var it = c.entries.iterator();
    while (it.next()) |kv| {
        if (c.frame - kv.value_ptr.touched > c.evict_after) {
            kv.value_ptr.info.deinit(c.gpa);
            // a removal leaves the other entries where they are
            c.entries.removeByPtr(kv.key_ptr);
        }
    }
}
