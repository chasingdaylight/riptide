//! A merge under way (#719): one that stopped, at a conflict or by a hook,
//! has left `MERGE_HEAD` in git's folder, and the message git would commit
//! it with in `MERGE_MSG`.

const std = @import("std");

const Allocator = std.mem.Allocator;
const Io = std.Io;

/// The most of a message that is read.
const max_message = 64 << 10;

/// The first line of the message git has for the merge under way in the
/// repository whose git folder is `git_dir` (empty where it has none),
/// in `arena`; null when no merge is under way.
pub fn message(arena: Allocator, io: Io, git_dir: []const u8) Allocator.Error!?[]const u8 {
    if (git_dir.len == 0) return null;
    var dir = Io.Dir.cwd().openDir(io, git_dir, .{}) catch return null;
    defer dir.close(io);
    dir.access(io, "MERGE_HEAD", .{}) catch return null;
    const text = dir.readFileAlloc(io, "MERGE_MSG", arena, .limited(max_message)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return "",
    };
    return subject(text);
}

/// The first line of `text` that is neither blank nor one of git's comments.
pub fn subject(text: []const u8) []const u8 {
    var it = std.mem.tokenizeAny(u8, text, "\r\n");
    while (it.next()) |raw| {
        const l = std.mem.trim(u8, raw, " \t");
        if (l.len != 0 and l[0] != '#') return l;
    }
    return "";
}
