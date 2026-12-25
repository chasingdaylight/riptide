//! A process's memory and a thread's registers as the evaluator reads and
//! writes them through the engine. Ported from the RAD Debugger's
//! `rd_eval_space_read` and `rd_eval_space_write`
//! (`src/raddbg/raddbg_core.c`, their control entities' cases), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const debug = @import("../../debug/__root__.zig");
const eval = @import("../../debug/eval/__root__.zig");
const Engine = @import("Engine.zig");

const Allocator = std.mem.Allocator;
const core = eval.core;
const Handle = debug.engine.Handle;
const memory = debug.engine.memory;

/// The bytes of `process` from `min` to `max` as the engine has them, or
/// where a debug adapter debugs, as `dap` has them.
pub fn slice(engine: ?*Engine, dap: ?*debug.dap.Memory, a: Allocator, process: Handle, min: u64, max: u64) Allocator.Error!memory.Slice {
    if (dap) |m| {
        if (max <= min or max - min > 256 << 20) return .{};
        const data = try a.alloc(u8, @intCast(max - min));
        const bad = try a.alloc(u64, (data.len + 63) / 64);
        const changed = try a.alloc(u64, bad.len);
        @memset(bad, 0);
        @memset(changed, 0);
        const got = try m.read(min, data, bad, changed);
        return .{ .data = data, .byte_bad_flags = bad, .byte_changed_flags = changed, .stale = got.stale, .any_byte_bad = got.any_bad, .any_byte_changed = got.any_changed };
    }
    const e = engine orelse return .{};
    return memory.slice(e.ctrl, a, process, min, max, false, 0);
}

/// The bytes of `s` from the first, up to the first that could not be read.
pub fn readable(s: memory.Slice) []const u8 {
    for (0..s.data.len) |i| {
        if (i / 64 < s.byte_bad_flags.len and s.byte_bad_flags[i / 64] & (@as(u64, 1) << @intCast(i % 64)) != 0) return s.data[0..i];
    }
    return s.data;
}

/// `range` of `process`'s memory into `out`, without waiting. Bytes that
/// cannot be read fail it unless `info` is there to say which, as the
/// memory view asks. `stale` is set where a page is not read yet, or is of
/// an older generation.
pub fn readMemory(gpa: Allocator, e: ?*Engine, dap: ?*debug.dap.Memory, process: Handle, out: []u8, info: ?*core.SpaceRangeInfo, range: core.Range, stale: *bool) Allocator.Error!bool {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const s = try slice(e, dap, arena_state.allocator(), process, range.min, range.max);
    if (s.stale) stale.* = true;
    const n: usize = @intCast(range.len());
    if (s.data.len != n) return false;
    @memcpy(out[0..n], s.data);
    const i = info orelse return !s.any_byte_bad;
    const words = (n + 63) / 64;
    if (i.byte_bad_flags) |f| @memcpy(f[0..words], s.byte_bad_flags[0..words]);
    if (i.byte_changed_flags) |f| @memcpy(f[0..words], s.byte_changed_flags[0..words]);
    if (s.stale) i.flags |= core.SpaceRangeFlag.stale;
    if (s.any_byte_changed) i.flags |= core.SpaceRangeFlag.any_byte_changed;
    if (s.any_byte_bad) i.flags |= core.SpaceRangeFlag.any_byte_bad;
    return true;
}

/// `in` written at `range` of `process`'s memory; once written, the pages
/// are read again for up to 10 ms, so that the frame shows the new bytes.
pub fn writeMemory(e: *Engine, process: Handle, in: []const u8, range: core.Range) Allocator.Error!bool {
    const n: usize = @intCast(range.len());
    if (in.len < n or !e.ctrl.processWrite(process, range.min, in[0..n])) return false;
    var arena_state: std.heap.ArenaAllocator = .init(e.ctrl.gpa);
    defer arena_state.deinit();
    const end = e.ctrl.cache.nowUs() + 10_000;
    const ps = memory.page_size;
    var page = range.min / ps;
    while (page < (range.max + ps - 1) / ps) : (page += 1) {
        _ = arena_state.reset(.retain_capacity);
        const s = try memory.slice(e.ctrl, arena_state.allocator(), process, page * ps, (page + 1) * ps, true, end);
        if (!s.stale or e.ctrl.cache.nowUs() >= end) break;
    }
    return true;
}

/// `in` written over `range` of `thread`'s register block, the rest of it
/// as last read.
pub fn writeRegs(e: *Engine, thread: Handle, in: []const u8, range: core.Range) Allocator.Error!bool {
    var block = try e.ctrl.regBlock(thread);
    const bytes = std.mem.asBytes(&block);
    const min: usize = @intCast(@min(range.min, bytes.len));
    const max: usize = @intCast(@min(range.max, bytes.len));
    if (max <= min or in.len < max - min) return false;
    @memcpy(bytes[min..max], in[0 .. max - min]);
    return e.ctrl.threadWriteRegs(thread, &block);
}
