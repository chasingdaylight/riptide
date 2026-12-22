//! The files and forms with changes not saved, which the window asks about
//! before it closes, and saving them all.

const std = @import("std");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;

/// The question to ask before the window closes, in `arena`, naming what
/// has changes not saved; null when nothing has.
pub fn question(fr: *const Frame, arena: Allocator) Allocator.Error!?[]const u8 {
    var n: usize = 0;
    var name: []const u8 = "";
    for (fr.documents.list.items) |d| if (d.buf.isModified()) {
        n += 1;
        name = d.path;
    };
    for (fr.designs.list.items) |e| if (e.design()) |d| if (d.session.dirty()) {
        n += 1;
        name = e.path;
    };
    if (n == 0) return null;
    if (n == 1) return try arena.print("Save the changes to {s}?", .{std.Io.Dir.path.basename(name)});
    return try arena.print("Save the changes to {d} files?", .{n});
}

/// Saves every file and form with changes. Returns whether all were saved;
/// the status bar says why one was not.
pub fn saveAll(fr: *Frame, arena: Allocator) Allocator.Error!bool {
    const io = fr.io orelse return false;
    var all = true;
    for (fr.documents.list.items) |d| if (d.buf.isModified()) {
        fr.documents.save(io, d) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidUtf8, error.CannotWrite => {
                fr.setStatus(try arena.print("{s} was not saved: {t}", .{ d.path, err }));
                all = false;
            },
        };
    };
    for (fr.designs.list.items) |e| if (e.design()) |d| if (d.session.dirty()) {
        if (try d.save(io, arena)) |why| {
            fr.setStatus(why);
            all = false;
        }
    };
    return all;
}
