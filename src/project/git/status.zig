//! The working tree's state as `git status --porcelain=v2 --branch -z`
//! gives it: the branch and its upstream, and the changed files in the
//! groups a Git view shows (#342).

const std = @import("std");

const Allocator = std.mem.Allocator;

/// The arguments after `git` that give what `parse` reads.
pub const args = [_][]const u8{ "status", "--porcelain=v2", "--branch", "-z", "--untracked-files=all" };

/// A file's change in one group, as git's letter for it says.
pub const Change = enum {
    modified,
    type_changed,
    added,
    deleted,
    renamed,
    copied,
    /// Conflicted: changed on both sides, or the like.
    unmerged,
    untracked,

    fn of(c: u8) ?Change {
        return switch (c) {
            'M' => .modified,
            'T' => .type_changed,
            'A' => .added,
            'D' => .deleted,
            'R' => .renamed,
            'C' => .copied,
            'U' => .unmerged,
            else => null,
        };
    }

    pub fn word(self: Change) []const u8 {
        return switch (self) {
            .modified => "modified",
            .type_changed => "type changed",
            .added => "added",
            .deleted => "deleted",
            .renamed => "renamed",
            .copied => "copied",
            .unmerged => "conflicted",
            .untracked => "untracked",
        };
    }
};

pub const Group = enum { conflicted, staged, changed, untracked };

pub const File = struct {
    group: Group,
    change: Change,
    /// From the repository's top folder, with forward slashes.
    path: []const u8,
    /// The path it had, for one renamed or copied.
    from: []const u8 = "",
};

pub const Status = struct {
    /// The branch; empty when the head is detached.
    branch: []const u8 = "",
    /// The head's commit; empty before the first commit.
    commit: []const u8 = "",
    upstream: []const u8 = "",
    /// Whether the upstream's branch is there, as last fetched: git gives the counts only then.
    upstream_exists: bool = false,
    ahead: u32 = 0,
    behind: u32 = 0,
    /// By group, each by path.
    files: []const File = &.{},

    pub fn count(self: Status, g: Group) usize {
        var n: usize = 0;
        for (self.files) |f| n += @intFromBool(f.group == g);
        return n;
    }
};

pub const Error = Allocator.Error || error{Malformed};

/// Reads `out`, the output of `args`, into `arena`.
pub fn parse(arena: Allocator, out: []const u8) Error!Status {
    var s: Status = .{};
    var files: std.ArrayList(File) = .empty;
    var it = std.mem.splitScalar(u8, out, 0);
    while (it.next()) |entry| {
        if (entry.len == 0) continue;
        if (std.mem.startsWith(u8, entry, "# ")) {
            try header(arena, &s, entry[2..]);
            continue;
        }
        const kind = entry[0];
        switch (kind) {
            '?' => try files.append(arena, .{ .group = .untracked, .change = .untracked, .path = try arena.dupe(u8, try after(entry, 1)) }),
            // ignored files, asked for or not, are not shown
            '!' => {},
            '1', '2', 'u' => {
                // the fields before the path: 8 for an ordinary entry, 9 for a renamed one, 10 for a conflicted one
                const n: usize = switch (kind) {
                    '1' => 8,
                    '2' => 9,
                    else => 10,
                };
                const path = try arena.dupe(u8, try after(entry, n));
                const xy = try field(entry, 1);
                if (xy.len != 2) return error.Malformed;
                // a renamed or copied file's old path is the next entry
                const from = if (kind == '2') try arena.dupe(u8, it.next() orelse return error.Malformed) else "";
                if (kind == 'u') {
                    try files.append(arena, .{ .group = .conflicted, .change = .unmerged, .path = path });
                    continue;
                }
                if (Change.of(xy[0])) |c| try files.append(arena, .{ .group = .staged, .change = c, .path = path, .from = from });
                if (Change.of(xy[1])) |c| try files.append(arena, .{ .group = .changed, .change = c, .path = path, .from = if (c == .renamed or c == .copied) from else "" });
            },
            else => return error.Malformed,
        }
    }
    // the groups in the order a view shows them, each by path
    std.mem.sortUnstable(File, files.items, {}, struct {
        fn less(_: void, a: File, b: File) bool {
            if (a.group != b.group) return @backingInt(a.group) < @backingInt(b.group);
            return std.mem.order(u8, a.path, b.path) == .lt;
        }
    }.less);
    s.files = files.items;
    return s;
}

fn header(arena: Allocator, s: *Status, line: []const u8) Error!void {
    const sp = std.mem.findScalar(u8, line, ' ') orelse return;
    const key = line[0..sp];
    const value = line[sp + 1 ..];
    if (std.mem.eql(u8, key, "branch.oid")) {
        if (!std.mem.eql(u8, value, "(initial)")) s.commit = try arena.dupe(u8, value);
    } else if (std.mem.eql(u8, key, "branch.head")) {
        if (!std.mem.eql(u8, value, "(detached)")) s.branch = try arena.dupe(u8, value);
    } else if (std.mem.eql(u8, key, "branch.upstream")) {
        s.upstream = try arena.dupe(u8, value);
    } else if (std.mem.eql(u8, key, "branch.ab")) {
        var ab = std.mem.splitScalar(u8, value, ' ');
        const a = ab.next() orelse return error.Malformed;
        const b = ab.next() orelse return error.Malformed;
        if (a.len < 2 or b.len < 2) return error.Malformed;
        s.ahead = std.fmt.parseInt(u32, a[1..], 10) catch return error.Malformed;
        s.behind = std.fmt.parseInt(u32, b[1..], 10) catch return error.Malformed;
        s.upstream_exists = true;
    }
}

/// Field `n` of `entry`, from 0, split at spaces.
fn field(entry: []const u8, n: usize) Error![]const u8 {
    var it = std.mem.splitScalar(u8, entry, ' ');
    var i: usize = 0;
    while (it.next()) |f| : (i += 1) if (i == n) return f;
    return error.Malformed;
}

/// What follows the first `n` fields of `entry`: the path, which may hold spaces.
fn after(entry: []const u8, n: usize) Error![]const u8 {
    var at: usize = 0;
    for (0..n) |_| at = (std.mem.findScalarPos(u8, entry, at, ' ') orelse return error.Malformed) + 1;
    return entry[at..];
}
