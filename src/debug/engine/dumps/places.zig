//! Where the image of a dump's module may be on this machine: beside the
//! dump, where the program or the kernel had it, and in the symbol stores.

const std = @import("std");
const rstd = @import("rstd");
const info = @import("../../info/__root__.zig");
const Dump = @import("Dump.zig");

const Allocator = std.mem.Allocator;
const path = std.Io.Dir.path;
const kernel32 = rstd.win32.kernel32;

/// The files to look at for `module`, the first that is its image taken;
/// `path` is `localPath`'s.
pub fn images(a: Allocator, dump: *const Dump, module: *const Dump.Module, local: []const u8, folder: []const u8, symbols: ?*info.symbols.Symbols) Allocator.Error![]const []const u8 {
    const name = path.basenameWindows(module.path);
    var out: std.ArrayList([]const u8) = .empty;
    try out.appendSlice(a, &.{ try a.print("{s}/{s}", .{ folder, name }), local });
    // a 32-bit program finds its system folder under the other one's name
    const system = path.dirnameWindows(local) orelse "";
    if (dump.programArch() == .x86 and std.ascii.eqlIgnoreCase(path.basenameWindows(system), "system32")) {
        try out.append(a, try a.print("{s}\\SysWOW64\\{s}", .{ path.dirnameWindows(system) orelse "", name }));
    }
    // a small kernel dump has the name alone
    if (dump.isKernel() and path.dirnameWindows(local) == null and name.len != 0) {
        const root = try windowsFolder(a);
        try out.appendSlice(a, &.{ try a.print("{s}\\System32\\{s}", .{ root, name }), try a.print("{s}\\System32\\drivers\\{s}", .{ root, name }) });
    }
    if (symbols) |s| {
        const places = try s.imagePlaces(a, name, module.time_date_stamp, module.range.len());
        try out.appendSlice(a, places.folders);
        if (places.cache.len != 0) try out.append(a, places.cache);
    }
    return out.items;
}

/// `p`, which may be one of the kernel's, `\SystemRoot\...` or `\??\C:\...`,
/// as a program of this machine has it.
pub fn localPath(a: Allocator, p: []const u8) Allocator.Error![]const u8 {
    const drive = "\\??\\";
    const root = "\\SystemRoot\\";
    if (std.mem.startsWith(u8, p, drive)) return p[drive.len..];
    if (std.ascii.startsWithIgnoreCase(p, root)) return a.print("{s}\\{s}", .{ try windowsFolder(a), p[root.len..] });
    return p;
}

fn windowsFolder(a: Allocator) Allocator.Error![]const u8 {
    var wide: [rstd.win32.foundation.MAX_PATH:0]u16 = undefined;
    const n = kernel32.GetSystemWindowsDirectoryW(@ptrCast(&wide), wide.len);
    if (n == 0 or n >= wide.len) return "C:\\Windows";
    return rstd.bytes.winStrToUtf8Alloc(a, wide[0..n]) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => "C:\\Windows",
    };
}
