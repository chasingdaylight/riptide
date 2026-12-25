//! The git commands that change a repository, as the Git view runs them
//! (#345, #384): files and hunks staged and unstaged, changes discarded,
//! untracked files deleted, commits, a merge, a rebase, a cherry-pick or a
//! revert under way concluded, gone on with or given up, branches switched to, made and deleted, fetch, push and pull, and
//! the stash. Each is the arguments after `git`
//! (and `Query.prefix`); paths are from the repository's top folder, with
//! forward slashes, as `status` gives them. Credentials are git's own
//! helpers' to ask for.

const std = @import("std");
const Process = @import("../Process.zig");
const UnderWay = @import("UnderWay.zig");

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
    /// What is under way committed with the message git has for it.
    commit_under_way: UnderWay.Kind,
    /// The commit a rebase, a cherry-pick or a revert stopped at made of
    /// what is staged, with its own message and author, and the rest done.
    go_on: UnderWay.Kind,
    /// The commit it stopped at left out, and the rest done.
    skip: UnderWay.Kind,
    /// What is under way given up, and what was resolved with it.
    abort: UnderWay.Kind,
    switch_branch: []const u8,
    /// A local branch made that tracks a remote's, given as `origin/topic`,
    /// and switched to.
    track_branch: []const u8,
    create_branch: []const u8,
    /// Refused by git for a branch whose commits are in no other it knows.
    delete_branch: []const u8,
    delete_unmerged_branch: []const u8,
    delete_remote_branch: struct { remote: []const u8, name: []const u8 },
    fetch,
    push,
    pull,
    stash,
    stash_pop,

    /// Whether it loses work, and is asked about first.
    pub fn loses(self: Action) bool {
        return switch (self) {
            .discard, .delete, .discard_hunk, .skip, .abort, .delete_branch, .delete_unmerged_branch, .delete_remote_branch => true,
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
            .commit_under_way => |k| switch (k) {
                .merge => "Committing the merge",
                .rebase => "Committing",
                .cherry_pick => "Committing the cherry-pick",
                .revert => "Committing the revert",
            },
            .go_on => |k| switch (k) {
                .merge => "Continuing the merge",
                .rebase => "Continuing the rebase",
                .cherry_pick => "Continuing the cherry-pick",
                .revert => "Continuing the revert",
            },
            .skip => "Skipping the commit",
            .abort => |k| switch (k) {
                .merge => "Aborting the merge",
                .rebase => "Aborting the rebase",
                .cherry_pick => "Aborting the cherry-pick",
                .revert => "Aborting the revert",
            },
            .switch_branch, .track_branch => "Switching branches",
            .create_branch => "Making the branch",
            .delete_branch, .delete_unmerged_branch => "Deleting the branch",
            .delete_remote_branch => "Deleting the remote's branch",
            .fetch => "Fetching",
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
        // the message's comments, as the files in conflict, left out
        .commit_under_way => arena.dupe([]const u8, &.{ "commit", "-q", "--no-edit", "--cleanup=strip" }),
        .go_on => |k| arena.dupe([]const u8, &.{ k.command(), "--continue" }),
        .skip => |k| arena.dupe([]const u8, &.{ k.command(), "--skip" }),
        .abort => |k| arena.dupe([]const u8, &.{ k.command(), "--abort" }),
        .switch_branch => |b| arena.dupe([]const u8, &.{ "switch", "-q", b }),
        .create_branch => |b| arena.dupe([]const u8, &.{ "switch", "-q", "-c", b }),
        .track_branch => |b| arena.dupe([]const u8, &.{ "switch", "-q", "--track", b }),
        .delete_branch => |b| arena.dupe([]const u8, &.{ "branch", "-q", "-d", "--", b }),
        .delete_unmerged_branch => |b| arena.dupe([]const u8, &.{ "branch", "-q", "-D", "--", b }),
        .delete_remote_branch => |b| arena.dupe([]const u8, &.{ "push", "-q", b.remote, "--delete", try arena.print("refs/heads/{s}", .{b.name}) }),
        .fetch => arena.dupe([]const u8, &.{ "fetch", "-q" }),
        .push => if (repo.has_upstream)
            arena.dupe([]const u8, &.{ "push", "-q" })
        else
            arena.dupe([]const u8, &.{ "push", "-q", "-u", "origin", "HEAD" }),
        .pull => arena.dupe([]const u8, &.{ "pull", "-q" }),
        .stash => arena.dupe([]const u8, &.{ "stash", "push", "-q" }),
        .stash_pop => arena.dupe([]const u8, &.{ "stash", "pop", "-q" }),
    };
}

/// This process's environment, in `arena`, for a command that would open
/// an editor on a message it has: the message is taken as it is, whatever
/// editor the user's settings or environment name.
pub fn environment(arena: Allocator) Allocator.Error![]const Process.Variable {
    var map = std.process.Environ.createMap(.{ .block = .global }, arena) catch return error.OutOfMemory;
    try map.put("GIT_EDITOR", "true");
    const out = try arena.alloc(Process.Variable, map.count());
    for (out, map.keys(), map.values()) |*d, k, v| d.* = .{ .name = k, .value = v };
    return out;
}

/// `head`, then `--` and `paths`, so that no path reads as an option.
fn withPaths(arena: Allocator, head: []const []const u8, paths: []const []const u8) Allocator.Error![]const []const u8 {
    return std.mem.concat(arena, []const u8, &.{ head, &.{"--"}, paths });
}

/// Whether `name` may name a new branch: not empty, without a space, and
/// not one git reads as an option.
pub fn branchNameOk(name: []const u8) bool {
    if (name.len == 0 or name[0] == '-') return false;
    return std.mem.findAny(u8, name, " \t~^:?*[\\") == null;
}
