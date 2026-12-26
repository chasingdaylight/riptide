//! Writing a crash dump of a debuggee that is stopped (#704): RIPTIDE's
//! own, as the RAD Debugger only opens them. The dump has the exception the
//! debuggees are stopped at; without one it has a breakpoint in the thread
//! selected, as WinDbg's `.dump` does, so that it opens there.

const std = @import("std");
const rstd = @import("rstd");
const types = @import("../types.zig");
const paths = @import("../paths.zig");
const Ctrl = @import("../Ctrl.zig");

const Allocator = std.mem.Allocator;
const demon = rstd.demon;
const Handle = types.Handle;
const Msg = types.Msg;

/// STATUS_BREAKPOINT
const breakpoint: u32 = 0x80000003;

/// The exception of a stop.
pub const Exception = struct {
    thread: Handle,
    process: Handle,
    code: u32,
    address: u64,
    /// EXCEPTION_RECORD's, of an access violation: the kind and the address.
    params: ?[2]u64,

    pub fn of(ev: demon.Event) Exception {
        const kind: ?u64 = switch (ev.exception_kind) {
            .memory_read => 0,
            .memory_write => 1,
            .memory_execute => 8,
            .null, .cpp_throw => null,
        };
        return .{
            .thread = ev.thread,
            .process = ev.process,
            .code = ev.code,
            .address = ev.instruction_pointer,
            .params = if (kind) |k| .{ k, ev.address } else null,
        };
    }
};

/// The message `write_crash_dump`: its file written, or an error.
pub fn write(c: *Ctrl, arena: Allocator, m: *const Msg) !void {
    const why = try tryWrite(c, arena, m) orelse return c.pushEvents(&.{.{ .kind = .crash_dump_written, .msg_id = m.msg_id, .parent = m.parent, .string = m.path }});
    try c.pushEvents(&.{.{ .kind = .@"error", .msg_id = m.msg_id, .string = try arena.print("The crash dump {s} could not be written: {s}", .{ paths.fileName(m.path), why }) }});
}

/// Writes it, or says why not, and leaves no file then.
fn tryWrite(c: *Ctrl, arena: Allocator, m: *const Msg) !?[]const u8 {
    if (types.isDump(m.parent)) return "it would be of a crash dump";
    if (types.isRemote(m.parent)) return "it would be of a target behind a gdb server";
    const path = try paths.normalized(arena, m.path);
    const cwd = std.Io.Dir.cwd();
    const file = cwd.createFile(c.io, path, .{ .exclusive = true }) catch |err| return switch (err) {
        error.PathAlreadyExists => "a file of that name exists",
        else => "the file could not be made",
    };
    var thread = m.entity;
    var exception: demon.Demon.DumpException = .{ .code = breakpoint, .address = c.ipFromThread(thread) };
    if (c.exception) |*e| if (e.process.eql(m.parent)) {
        thread = e.thread;
        exception = .{ .code = e.code, .address = e.address, .parameters = if (e.params) |*p| p else &.{} };
    };
    const written = c.machines.writeDump(m.parent, file.handle, .{ .thread = thread, .exception = exception, .full_memory = m.full_memory });
    file.close(c.io);
    if (written) return null else |err| {
        cwd.deleteFile(c.io, path) catch {};
        return switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            error.NoSuchProcess => "the program is gone",
            error.DumpFailed => "Windows could not write it",
        };
    }
}
