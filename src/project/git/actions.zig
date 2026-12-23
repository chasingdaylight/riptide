//! The git commands that change a repository, as the Git view runs them
//! (#345, #384): files and hunks staged and unstaged, changes discarded,
//! untracked files deleted, commits, branches switched to and made, push
//! and pull, and the stash. Each is the arguments after `git`
//! (and `Query.prefix`); paths are from the repository's top folder, with
//! forward slashes, as `status` gives them. Credentials are git's own
//! helpers' to ask for.

// cspell:ignore unstaging

const std = @import("std");

const Allocator = std.mem.Allocator;

pub const Action = union(enum) {
    stage: []const []const u8,
    unstage: []const []const u8,
    /// The working tree's changes given up for the index's.
    discard: []const []const u8,
    /// Untracked files deleted.
    delete: []const []const u8,
    /// A hunk's patch (`hunk.patch`), on standard input, applied to the
    /// index, taken out of it, or taken out of the working tree.
    stage_hunk,
    unstage_hunk,
    discard_hunk,
    /// The message comes on standard input.
    commit,
    switch_branch: []const u8,
    create_branch: []const u8,
    push,
    pull,
    stash,
    stash_pop,

    /// Whether it loses work, and is asked about first.
    pub fn loses(self: Action) bool {
        return switch (self) {
            .discard, .delete, .discard_hunk => true,
            else => false,
        };
    }

    /// What it does, for the status bar: "Staging", "Pushing".
    pub fn doing(self: Action) []const u8 {
        return switch (self) {
            .stage => "Staging",
            .unstage => "Unstaging",
            .discard => "Discarding",
            .delete => "Deleting",
            .stage_hunk => "Staging the hunk",
            .unstage_hunk => "Unstaging the hunk",
            .discard_hunk => "Discarding the hunk",
            .commit => "Committing",
            .switch_branch => "Switching branches",
            .create_branch => "Making the branch",
            .push => "Pushing",
            .pull => "Pulling",
            .stash => "Stashing",
            .stash_pop => "Popping the stash",
        };
    }
};

/// What the repository is, as its status says.
pub const Repo = struct {
    /// Whether HEAD names a commit; before the first, unstage is `rm --cached`.
    has_commits: bool,
    /// Whether the branch has an upstream; without one, push sets `origin`'s.
    has_upstream: bool,
};

/// The arguments of `action` in `arena`.
pub fn args(arena: Allocator, action: Action, repo: Repo) Allocator.Error![]const []const u8 {
    return switch (action) {
        .stage => |paths| withPaths(arena, &.{ "add", "-A" }, paths),
        .unstage => |paths| if (repo.has_commits)
            withPaths(arena, &.{ "restore", "--staged" }, paths)
        else
            withPaths(arena, &.{ "rm", "--cached", "-q", "-r" }, paths),
        .discard => |paths| withPaths(arena, &.{ "restore", "--worktree" }, paths),
        .delete => |paths| withPaths(arena, &.{ "clean", "-f", "-q" }, paths),
        .stage_hunk => arena.dupe([]const u8, &.{ "apply", "--cached", "--whitespace=nowarn", "-" }),
        .unstage_hunk => arena.dupe([]const u8, &.{ "apply", "--cached", "-R", "--whitespace=nowarn", "-" }),
        .discard_hunk => arena.dupe([]const u8, &.{ "apply", "-R", "--whitespace=nowarn", "-" }),
        .commit => arena.dupe([]const u8, &.{ "commit", "-q", "-F", "-" }),
        .switch_branch => |b| arena.dupe([]const u8, &.{ "switch", "-q", b }),
        .create_branch => |b| arena.dupe([]const u8, &.{ "switch", "-q", "-c", b }),
        .push => if (repo.has_upstream)
            arena.dupe([]const u8, &.{ "push", "-q" })
        else
            arena.dupe([]const u8, &.{ "push", "-q", "-u", "origin", "HEAD" }),
        .pull => arena.dupe([]const u8, &.{ "pull", "-q" }),
        .stash => arena.dupe([]const u8, &.{ "stash", "push", "-q" }),
        .stash_pop => arena.dupe([]const u8, &.{ "stash", "pop", "-q" }),
    };
}

/// `head`, then `--` and `paths`, so that no path reads as an option.
fn withPaths(arena: Allocator, head: []const []const u8, paths: []const []const u8) Allocator.Error![]const []const u8 {
    return std.mem.concat(arena, []const u8, &.{ head, &.{"--"}, paths });
}

/// The arguments that list the local branches, a name a line.
pub const branches_args = [_][]const u8{ "for-each-ref", "--format=%(refname:short)", "refs/heads" };

/// Whether `name` may name a new branch: not empty, without a space, and
/// not one git reads as an option.
pub fn branchNameOk(name: []const u8) bool {
    if (name.len == 0 or name[0] == '-') return false;
    return std.mem.findAny(u8, name, " \t~^:?*[\\") == null;
}
