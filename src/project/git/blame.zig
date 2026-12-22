//! Who last changed each line of a file, as `git blame --porcelain` gives
//! it (#344), of the text given on its standard input (`--contents -`), so
//! that it fits the text as it is now; lines not committed have none.

const std = @import("std");

const Allocator = std.mem.Allocator;

/// The arguments after `git` that blame `path`, from the repository's top
/// folder, with the text on standard input.
pub fn args(arena: Allocator, path: []const u8) Allocator.Error![]const []const u8 {
    return arena.dupe([]const u8, &.{ "blame", "--porcelain", "--contents", "-", "--", path });
}

pub const Commit = struct {
    hash: []const u8,
    author: []const u8 = "",
    /// Seconds since 1970.
    time: i64 = 0,
    summary: []const u8 = "",
};

/// Each line's commit, by line from 0; null for a line not committed.
pub const Blame = struct {
    lines: []const ?*const Commit,
    /// The oldest and newest commits' times, for colors by age.
    oldest: i64 = 0,
    newest: i64 = 0,
};

pub const Error = Allocator.Error || error{Malformed};

/// Reads `out` into `arena`; its strings point into `out`.
pub fn parse(arena: Allocator, out: []const u8) Error!Blame {
    var commits: std.StringHashMapUnmanaged(*Commit) = .empty;
    var lines: std.ArrayList(?*const Commit) = .empty;
    var it = std.mem.splitScalar(u8, out, '\n');
    var current: ?*Commit = null;
    while (it.next()) |raw| {
        const line = std.mem.trimEnd(u8, raw, "\r");
        if (line.len == 0) continue;
        // the line's text ends its entry
        if (line[0] == '\t') {
            current = null;
            continue;
        }
        if (current) |c| {
            const sp = std.mem.findScalar(u8, line, ' ') orelse continue;
            const key = line[0..sp];
            const value = line[sp + 1 ..];
            if (std.mem.eql(u8, key, "author")) {
                c.author = value;
            } else if (std.mem.eql(u8, key, "author-time")) {
                c.time = std.fmt.parseInt(i64, value, 10) catch return error.Malformed;
            } else if (std.mem.eql(u8, key, "summary")) c.summary = value;
            continue;
        }
        // `HASH ORIGINAL FINAL [COUNT]` begins an entry
        var f = std.mem.tokenizeScalar(u8, line, ' ');
        const hash = f.next() orelse return error.Malformed;
        _ = f.next() orelse return error.Malformed;
        const final = std.fmt.parseInt(usize, f.next() orelse return error.Malformed, 10) catch return error.Malformed;
        if (hash.len < 7 or final == 0) return error.Malformed;
        const gop = try commits.getOrPut(arena, hash);
        if (!gop.found_existing) {
            const c = try arena.create(Commit);
            c.* = .{ .hash = hash };
            gop.value_ptr.* = c;
        }
        current = gop.value_ptr.*;
        while (lines.items.len < final) try lines.append(arena, null);
        lines.items[final - 1] = gop.value_ptr.*;
    }
    var b: Blame = .{ .lines = lines.items };
    var first = true;
    // a line not committed has a hash of zeros
    for (lines.items) |*l| if (l.*) |c| {
        if (std.mem.findNone(u8, c.hash, "0") == null) {
            l.* = null;
            continue;
        }
        if (first or c.time < b.oldest) b.oldest = c.time;
        if (first or c.time > b.newest) b.newest = c.time;
        first = false;
    };
    return b;
}
