//! The branches as `git for-each-ref` lists them (#719): the local ones
//! and those of the remotes, as last fetched.

const std = @import("std");

const Allocator = std.mem.Allocator;

/// The arguments after `git` that give what `parse` reads: a full name a
/// line, and what it points to where it is only a pointer (`origin/HEAD`).
pub const args = [_][]const u8{ "for-each-ref", "--format=%(refname) %(symref)", "refs/heads", "refs/remotes" };

pub const local_prefix = "refs/heads/";
pub const remote_prefix = "refs/remotes/";

pub const Branch = struct {
    /// `topic`, of a remote's too.
    name: []const u8,
    /// The remote it is on; empty for a local one.
    remote: []const u8 = "",
    /// The full name.
    ref: []const u8,

    /// The branch the full name `ref` gives, or null.
    pub fn of(ref: []const u8) ?Branch {
        if (std.mem.startsWith(u8, ref, local_prefix)) return .{ .name = ref[local_prefix.len..], .ref = ref };
        if (!std.mem.startsWith(u8, ref, remote_prefix)) return null;
        const rest = ref[remote_prefix.len..];
        const slash = std.mem.findScalar(u8, rest, '/') orelse return null;
        return .{ .remote = rest[0..slash], .name = rest[slash + 1 ..], .ref = ref };
    }

    /// `topic`, or `origin/topic`.
    pub fn shown(self: Branch) []const u8 {
        return if (self.remote.len == 0) self.name else self.ref[remote_prefix.len..];
    }
};

/// Reads `out`, the output of `args`, into `arena`: the local branches,
/// then the remotes'.
pub fn parse(arena: Allocator, out: []const u8) Allocator.Error![]const Branch {
    var list: std.ArrayList(Branch) = .empty;
    var it = std.mem.tokenizeAny(u8, out, "\r\n");
    while (it.next()) |l| {
        const sp = std.mem.findScalar(u8, l, ' ') orelse l.len;
        const b = Branch.of(l[0..sp]) orelse continue;
        // a pointer to another of the remote's branches
        if (b.remote.len != 0 and std.mem.trim(u8, l[sp..], " ").len != 0) continue;
        try list.append(arena, Branch.of(try arena.dupe(u8, b.ref)) orelse continue);
    }
    return list.items;
}

/// Whether `list` has a local branch named `name`.
pub fn hasLocal(list: []const Branch, name: []const u8) bool {
    for (list) |b| if (b.remote.len == 0 and std.mem.eql(u8, b.name, name)) return true;
    return false;
}
