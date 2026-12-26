//! For the tests: `testing.io` with a disk on which the change numbered
//! `at` fails, a write after half of it, and with `after` every later one
//! too: as if the program had ended there, or the disk had gone.

const std = @import("std");

const Io = std.Io;
const testing = std.testing;
const never = std.math.maxInt(usize);

var at: usize = never;
var after = false;
/// The changes made since `fail`.
pub var count: usize = 0;
var table: Io.VTable = undefined;

pub fn io() Io {
    table = testing.io.vtable.*;
    table.dirCreateFile = create;
    table.dirDeleteFile = delete;
    table.fileWritePositional = write;
    table.fileSetLength = setLength;
    table.fileSync = sync;
    return .{ .userdata = testing.io.userdata, .vtable = &table };
}

pub fn fail(number: usize, all_after: bool) void {
    at = number;
    after = all_after;
    count = 0;
}

pub fn heal() void {
    at = never;
    after = false;
}

fn fails() bool {
    defer count += 1;
    return count == at or (after and count > at);
}

fn create(ctx: ?*anyopaque, d: Io.Dir, path: []const u8, flags: Io.Dir.CreateFileOptions) Io.File.OpenError!Io.File {
    if (fails()) return error.AccessDenied;
    return testing.io.vtable.dirCreateFile(ctx, d, path, flags);
}

fn delete(ctx: ?*anyopaque, d: Io.Dir, path: []const u8) Io.Dir.DeleteFileError!void {
    if (fails()) return error.AccessDenied;
    return testing.io.vtable.dirDeleteFile(ctx, d, path);
}

fn write(ctx: ?*anyopaque, f: Io.File, header: []const u8, data: []const []const u8, splat: usize, offset: u64) Io.File.WritePositionalError!usize {
    const first = count == at;
    if (!fails()) return testing.io.vtable.fileWritePositional(ctx, f, header, data, splat, offset);
    if (first) _ = try testing.io.vtable.fileWritePositional(ctx, f, "", &.{data[0][0 .. data[0].len / 2]}, 1, offset);
    return error.NoSpaceLeft;
}

fn setLength(ctx: ?*anyopaque, f: Io.File, n: u64) Io.File.SetLengthError!void {
    if (fails()) return error.InputOutput;
    return testing.io.vtable.fileSetLength(ctx, f, n);
}

fn sync(ctx: ?*anyopaque, f: Io.File) Io.File.SyncError!void {
    if (fails()) return error.InputOutput;
    return testing.io.vtable.fileSync(ctx, f);
}
