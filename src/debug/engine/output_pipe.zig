//! RIPTIDE's, not the reference's (#329): a launched program's standard
//! output and error through a pipe, read on a thread of their own until
//! the program and what it started close it, each read pushed to the
//! interface as an `output` event with the launch message's ID.

const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");
const Ctrl = @import("Ctrl.zig");

const Allocator = std.mem.Allocator;
const Atomic = std.atomic.Value;
const HANDLE = rstd.win32.foundation.HANDLE;
const kernel32 = rstd.win32.kernel32;

/// A pipe whose write end a launched program inherits.
pub const Pipe = struct {
    read: HANDLE,
    write: HANDLE,

    /// A new pipe; null where Windows cannot make one.
    pub fn make() ?Pipe {
        var read: ?HANDLE = null;
        var write: ?HANDLE = null;
        if (kernel32.CreatePipe(&read, &write, null, 0) == 0) return null;
        const r = read orelse return null;
        const w = write orelse return null;
        if (kernel32.SetHandleInformation(w, 1, .{ .INHERIT = 1 }) == 0) {
            _ = kernel32.CloseHandle(r);
            _ = kernel32.CloseHandle(w);
            return null;
        }
        return .{ .read = r, .write = w };
    }
};

/// A pipe's read end and the thread reading it.
pub const Reader = struct {
    read: HANDLE,
    thread: std.Thread,
    /// Set by the thread as it ends.
    done: *Atomic(bool),
};

/// Reads `read` on a thread of its own, which `stopAll` ends; `read` is
/// the reader's from then on.
pub fn start(c: *Ctrl, read: HANDLE, msg_id: types.MsgId) (Allocator.Error || std.Thread.SpawnError)!void {
    try c.readers.ensureUnusedCapacity(c.gpa, 1);
    const done = try c.gpa.create(Atomic(bool));
    errdefer c.gpa.destroy(done);
    done.* = .init(false);
    const thread = try std.Thread.spawn(.{}, readAll, .{ c, read, msg_id, done });
    c.readers.appendAssumeCapacity(.{ .read = read, .thread = thread, .done = done });
}

fn readAll(c: *Ctrl, read: HANDLE, msg_id: types.MsgId, done: *Atomic(bool)) void {
    defer done.store(true, .release);
    var buf: [4096]u8 = undefined;
    while (true) {
        var n: u32 = 0;
        if (kernel32.ReadFile(read, &buf, buf.len, &n, null) == 0 or n == 0) break;
        c.pushEvents(&.{.{ .kind = .output, .msg_id = msg_id, .string = buf[0..n] }}) catch break;
    }
}

/// Ends the readers, once the programs are killed: a read still waiting
/// on a program's children is canceled until the thread ends.
pub fn stopAll(c: *Ctrl) void {
    for (c.readers.items) |r| {
        while (!r.done.load(.acquire)) {
            _ = kernel32.CancelSynchronousIo(r.thread.getHandle());
            std.Thread.yield() catch {};
        }
        r.thread.join();
        _ = kernel32.CloseHandle(r.read);
        c.gpa.destroy(r.done);
    }
    c.readers.deinit(c.gpa);
}
