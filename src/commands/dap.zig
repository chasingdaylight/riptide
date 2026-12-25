//! riptide dap: a debug adapter on standard input and output, which the
//! window starts as it starts any other (`debug_adapter`, #705). The one
//! there is, `dbgeng`, is on Windows's Debugger Engine; it is rstd's
//! (`rstd.windows.dbgeng.Adapter`).

const std = @import("std");
const sysinfo = @import("builtin");
const rstd = @import("rstd");

const Allocator = std.mem.Allocator;

pub const usage = "riptide dap dbgeng [--symbols FOLDER]...";

/// Serves the client until it is gone. `--symbols` names a folder laid out
/// as a symbol store. Returns the program's exit code.
pub fn run(gpa: Allocator, arena: Allocator, io: std.Io, args: []const []const u8) !u8 {
    var stores: std.ArrayList([]const u8) = .empty;
    var i: usize = 1;
    while (i + 1 < args.len and std.mem.eql(u8, args[i], "--symbols")) : (i += 2) try stores.append(arena, args[i + 1]);
    if (args.len == 0 or !std.mem.eql(u8, args[0], "dbgeng") or i != args.len) return refuse(io, "Usage: " ++ usage ++ "\n", 2);
    if (sysinfo.target.os.tag != .windows) return refuse(io, "riptide dap: Windows's Debugger Engine is on Windows only\n", 1);
    const dbgeng = rstd.windows.dbgeng;
    var c: dbgeng.C = .init(gpa);
    defer c.deinit();
    try dbgeng.Adapter.serve(gpa, io, rstd.io.stdin().handle, rstd.io.stdout().handle, .{
        .name = "RIPTIDE's dbgeng",
        .language = c.language(),
        .symbols = .{ .stores = stores.items },
    });
    return 0;
}

fn refuse(io: std.Io, text: []const u8, code: u8) u8 {
    rstd.io.stderr().writeStreamingAll(io, text) catch {};
    return code;
}
