//! The address of a module's thread-local storage for a thread, through
//! the artifact cache. Ported from the RAD Debugger's
//! `dbg_engine/dbg_engine_ctrl.c` (`d_thread_get_module_tls_vaddr`,
//! `d_tls_vaddr_artifact_create`, `d_cached_tls_vaddr_from_thread_module`)
//! at d33d0a49 (MIT; Epic Games Tools).
// cspell:ignore vaddr

const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");
const Ctrl = @import("Ctrl.zig");

const Allocator = std.mem.Allocator;
const artifact = rstd.artifact;
const Handle = types.Handle;

const Key = extern struct { thread: Handle, module: Handle };

/// `d_thread_get_module_tls_vaddr`: null where it cannot be read now.
pub fn moduleTlsVaddr(c: *Ctrl, thread: Handle, module: Handle) ?u64 {
    if (thread.isZero() or module.isZero()) return null;
    return c.dmn.moduleTlsVaddr(thread, module);
}

/// `d_tls_vaddr_artifact_create`.
fn create(ctx: ?*anyopaque, key_bytes: []const u8, cancel: *const std.atomic.Value(bool), status: *artifact.Status, gen: *u64) artifact.Artifact {
    _ = cancel;
    _ = gen;
    // zwanzig-disable-next-line optional-unwrap -- the lookups always pass the engine
    const c: *Ctrl = @ptrCast(@alignCast(ctx.?));
    var key: Key = undefined;
    @memcpy(std.mem.asBytes(&key), key_bytes[0..@sizeOf(Key)]);
    const pre_run_gen = c.runGen();
    const got = moduleTlsVaddr(c, key.thread, key.module);
    const post_run_gen = c.runGen();
    if (got == null) {
        // a run in the way is retried; anything else failed
        status.* = if (pre_run_gen != post_run_gen or c.isRunning()) .need_retry else .failed;
    }
    return .{ .u64 = .{ got orelse 0, 0, 0, 0 } };
}

/// `d_cached_tls_vaddr_from_thread_module`: 0 where unknown by
/// `deadline_us`; `stale` is set where it is of an older run.
pub fn cachedTlsVaddr(c: *Ctrl, thread: Handle, module: Handle, deadline_us: u64, stale: ?*bool) Allocator.Error!u64 {
    var access: artifact.Access = .init(c.gpa);
    defer access.close(c.io);
    const key: Key = .{ .thread = thread, .module = module };
    const got = try c.cache.get(&access, std.mem.asBytes(&key), .{ .create = create, .ctx = c }, deadline_us);
    if (stale) |p| p.* = got.stale;
    return got.artifact.u64[0];
}
