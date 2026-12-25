//! A merge (#719), a rebase, a cherry-pick or a revert (#742) under way:
//! one that stopped, at a conflict or by a hook, leaves its files in git's
//! folder, and the message git would commit with in `MERGE_MSG`. A rebase
//! has a folder of its own, and a cherry-pick or a revert of several
//! commits a list of those left (`sequencer/todo`), which stays when the
//! one it stopped at was committed by hand.

const std = @import("std");

// cspell:ignore msgnum
const Allocator = std.mem.Allocator;
const Io = std.Io;

/// The most of a file that is read.
const max_file = 64 << 10;

const UnderWay = @This();

pub const Kind = enum {
    merge,
    rebase,
    cherry_pick,
    revert,

    /// git's command for it.
    pub fn command(self: Kind) []const u8 {
        return switch (self) {
            .merge => "merge",
            .rebase => "rebase",
            .cherry_pick => "cherry-pick",
            .revert => "revert",
        };
    }
};

kind: Kind,
/// The first line of the message git has for the commit it stopped at, if
/// any; not read for a rebase, whose own `--continue` alone keeps the
/// commit's author.
message: []const u8 = "",
/// What a rebase puts on another base: a branch, or empty for a commit.
branch: []const u8 = "",
/// The commit a rebase is at, from 1, and how many it has; 0 for unknown.
step: u32 = 0,
steps: u32 = 0,

/// What is under way in the repository whose git folder is `git_dir`
/// (empty where it has none), in `arena`; null for nothing.
pub fn read(arena: Allocator, io: Io, git_dir: []const u8) Allocator.Error!?UnderWay {
    if (git_dir.len == 0) return null;
    var dir = Io.Dir.cwd().openDir(io, git_dir, .{}) catch return null;
    defer dir.close(io);
    // a rebase's commits are picked and merged, so it comes first
    if (exists(io, dir, "rebase-merge")) return try rebase(arena, io, dir, "rebase-merge/", "msgnum", "end");
    // `git am` uses the same folder
    if (exists(io, dir, "rebase-apply") and !exists(io, dir, "rebase-apply/applying")) return try rebase(arena, io, dir, "rebase-apply/", "next", "last");
    const kind: Kind = if (exists(io, dir, "MERGE_HEAD"))
        .merge
    else if (exists(io, dir, "CHERRY_PICK_HEAD"))
        .cherry_pick
    else if (exists(io, dir, "REVERT_HEAD"))
        .revert
    else
        return .{ .kind = sequenced(try text(arena, io, dir, "sequencer/todo")) orelse return null };
    return .{ .kind = kind, .message = subject(try text(arena, io, dir, "MERGE_MSG")) };
}

fn exists(io: Io, dir: Io.Dir, name: []const u8) bool {
    dir.access(io, name, .{}) catch return false;
    return true;
}

/// The file `name` of `dir`, empty where it cannot be read.
fn text(arena: Allocator, io: Io, dir: Io.Dir, name: []const u8) Allocator.Error![]const u8 {
    return dir.readFileAlloc(io, name, arena, .limited(max_file)) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => "",
    };
}

fn rebase(arena: Allocator, io: Io, dir: Io.Dir, comptime folder: []const u8, comptime step: []const u8, comptime steps: []const u8) Allocator.Error!UnderWay {
    const heads = "refs/heads/";
    const head = std.mem.trim(u8, try text(arena, io, dir, folder ++ "head-name"), " \r\n");
    return .{
        .kind = .rebase,
        .branch = if (std.mem.startsWith(u8, head, heads)) head[heads.len..] else "",
        .step = number(try text(arena, io, dir, folder ++ step)),
        .steps = number(try text(arena, io, dir, folder ++ steps)),
    };
}

fn number(s: []const u8) u32 {
    return std.fmt.parseInt(u32, std.mem.trim(u8, s, " \r\n"), 10) catch 0;
}

/// What the list of commits left, `todo`, is of, by its first command.
pub fn sequenced(todo: []const u8) ?Kind {
    const line = subject(todo);
    const word = line[0 .. std.mem.findScalar(u8, line, ' ') orelse line.len];
    if (std.mem.eql(u8, word, "pick") or std.mem.eql(u8, word, "p")) return .cherry_pick;
    if (std.mem.eql(u8, word, "revert")) return .revert;
    return null;
}

/// The first line of `s` that is neither blank nor one of git's comments.
pub fn subject(s: []const u8) []const u8 {
    var it = std.mem.tokenizeAny(u8, s, "\r\n");
    while (it.next()) |raw| {
        const l = std.mem.trim(u8, raw, " \t");
        if (l.len != 0 and l[0] != '#') return l;
    }
    return "";
}
