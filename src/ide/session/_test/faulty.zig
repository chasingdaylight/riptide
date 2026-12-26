//! For the tests: `testing.io` with a disk that fails where it is told to.

const std = @import("std");

const Io = std.Io;
const testing = std.testing;

pub const Fault = enum {
    none,
    /// Half of what is written gets there, and then the disk is full.
    full,
    sync,
    rename,
    create,
};
pub var fault: Fault = .none;

var table: Io.VTable = undefined;

pub fn io() Io {
    table = testing.io.vtable.*;
    table.operate = operate;
    table.fileSync = sync;
    table.dirRename = rename;
    table.dirCreateFile = create;
    return .{ .userdata = testing.io.userdata, .vtable = &table };
}

fn operate(ctx: ?*anyopaque, op: Io.Operation) Io.Cancelable!Io.Operation.Result {
    if (fault != .full or op != .file_write_streaming) return testing.io.vtable.operate(ctx, op);
    const w = op.file_write_streaming;
    if (w.data[0].len < 2) return .{ .file_write_streaming = error.NoSpaceLeft };
    var half = w;
    half.data = &.{w.data[0][0 .. w.data[0].len / 2]};
    return testing.io.vtable.operate(ctx, .{ .file_write_streaming = half });
}

fn sync(ctx: ?*anyopaque, f: Io.File) Io.File.SyncError!void {
    if (fault == .sync) return error.InputOutput;
    return testing.io.vtable.fileSync(ctx, f);
}

fn rename(ctx: ?*anyopaque, a: Io.Dir, from: []const u8, b: Io.Dir, to: []const u8) Io.Dir.RenameError!void {
    if (fault == .rename) return error.AccessDenied;
    return testing.io.vtable.dirRename(ctx, a, from, b, to);
}

fn create(ctx: ?*anyopaque, d: Io.Dir, path: []const u8, flags: Io.Dir.CreateFileOptions) Io.File.OpenError!Io.File {
    if (fault == .create) return error.AccessDenied;
    return testing.io.vtable.dirCreateFile(ctx, d, path, flags);
}
