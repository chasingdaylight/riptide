//! The Git view's commands that change the repository (#384), on the file
//! selected in a Git tab or on a group's files: stage, unstage, discard (a
//! changed file's changes, an untracked file deleted; asked about first),
//! commit with the view's message, switch to a branch from their list or
//! make one, push, pull, stash and pop the stash (`git_actions.zig`).

const std = @import("std");
const git_actions = @import("git_actions.zig");
const git_view = @import("git_view.zig");
const project_mod = @import("../project/__root__.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const core = ui.core;
const status = project_mod.git.status;
const actions = project_mod.git.actions;
const Spec = ui.commands.Spec;

pub const Kind = enum { git_stage, git_unstage, git_discard, git_stage_all, git_unstage_all, git_commit, git_switch_branch, git_create_branch, git_push, git_pull, git_stash, git_stash_pop };

pub const specs = [_]Spec{
    .{ .name = "git_stage", .display_name = "Stage", .description = "Stages the file selected in the Git view.", .search_tags = "git,add,stage,index" },
    .{ .name = "git_unstage", .display_name = "Unstage", .description = "Takes the selected file's staged changes out of the index.", .search_tags = "git,restore,unstage,index" },
    .{ .name = "git_discard", .display_name = "Discard Changes", .description = "Gives up the selected file's changes, or deletes it if untracked; asked about first.", .search_tags = "git,restore,discard,clean,delete,revert" },
    .{ .name = "git_stage_all", .display_name = "Stage All", .description = "Stages every changed, untracked and conflicted file.", .search_tags = "git,add,stage,all" },
    .{ .name = "git_unstage_all", .display_name = "Unstage All", .description = "Takes every staged change out of the index.", .search_tags = "git,restore,unstage,all" },
    .{ .name = "git_commit", .display_name = "Commit", .description = "Commits what is staged, with the Git view's message.", .search_tags = "git,commit" },
    .{ .name = "git_switch_branch", .display_name = "Switch Branch", .description = "Switches to a local branch, from their list.", .search_tags = "git,branch,switch,checkout" },
    .{ .name = "git_create_branch", .display_name = "Create Branch", .description = "Makes a branch at the commit checked out, with the Git view's name, and switches to it.", .search_tags = "git,branch,new,create" },
    .{ .name = "git_push", .display_name = "Push", .description = "Pushes the branch to its upstream, or to origin's branch of its name.", .search_tags = "git,push,upload,remote" },
    .{ .name = "git_pull", .display_name = "Pull", .description = "Fetches the upstream and merges it, as git's settings say.", .search_tags = "git,pull,fetch,remote" },
    .{ .name = "git_stash", .display_name = "Stash", .description = "Puts the changes of the tracked files away in the stash.", .search_tags = "git,stash,shelve" },
    .{ .name = "git_stash_pop", .display_name = "Pop Stash", .description = "Brings back the changes last stashed.", .search_tags = "git,stash,pop" },
};

comptime {
    for (specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

/// The lister's tag for the branches.
pub const branches_tag = "git_branches";

/// What a Git tab keeps for the commands: the file its cursor is on, and
/// its message and new branch's name.
pub const Selection = struct {
    file: ?usize = null,
    message: []const u8 = "",
    branch: []const u8 = "",
};

/// Runs `kind` for the Git tab `tab` (the first Git tab where it is none),
/// with `string` for a file's path (from the repository's top folder), a
/// branch's name or a commit's message where given.
pub fn run(fr: *Frame, kind: Kind, tab: u64, string: []const u8, opener: core.Key) Allocator.Error!void {
    var arena_state: std.heap.ArenaAllocator = .init(fr.git_writes.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const sel = git_view.selection(fr, tab);
    const files = fr.git.status.files;
    // a file both staged and changed is in two groups: the one the command acts on
    const wanted: []const status.Group = switch (kind) {
        .git_unstage => &.{.staged},
        .git_discard => &.{ .changed, .untracked },
        else => &.{ .changed, .untracked, .conflicted },
    };
    const file: ?status.File = if (string.len != 0) fileOf(files, string, wanted) else if (sel.file) |i| (if (i < files.len) files[i] else null) else null;
    switch (kind) {
        .git_stage => {
            const f = file orelse return fr.setStatus("Select a file in the Git view");
            if (f.group == .staged) return;
            try git_actions.request(fr, .{ .stage = try pathsOf(arena, f) }, null);
        },
        .git_unstage => {
            const f = file orelse return fr.setStatus("Select a file in the Git view");
            if (f.group != .staged) return;
            try git_actions.request(fr, .{ .unstage = try pathsOf(arena, f) }, null);
        },
        .git_discard => {
            const f = file orelse return fr.setStatus("Select a file in the Git view");
            switch (f.group) {
                .changed => try git_actions.request(fr, .{ .discard = try pathsOf(arena, f) }, null),
                .untracked => try git_actions.request(fr, .{ .delete = try pathsOf(arena, f) }, null),
                .staged, .conflicted => fr.setStatus("Only a changed or untracked file's changes are discarded"),
            }
        },
        .git_stage_all => try groups(fr, arena, &.{ .changed, .untracked, .conflicted }, .stage),
        .git_unstage_all => try groups(fr, arena, &.{.staged}, .unstage),
        .git_commit => {
            const message = std.mem.trim(u8, if (string.len != 0) string else sel.message, " \r\n\t");
            if (message.len == 0) return fr.setStatus("Write the commit's message in the Git view first");
            if (fr.git.status.count(.staged) == 0) return fr.setStatus("Nothing is staged to commit");
            try git_actions.request(fr, .commit, message);
        },
        .git_switch_branch => {
            if (string.len != 0) return git_actions.request(fr, .{ .switch_branch = string }, null);
            try git_actions.listBranches(fr);
            fr.lister.openItems(branches_tag, opener);
            fr.panel_frame.menu_bar.leave();
        },
        .git_create_branch => {
            const name = std.mem.trim(u8, if (string.len != 0) string else sel.branch, " ");
            if (!actions.branchNameOk(name)) return fr.setStatus("Write a branch's name, without spaces, in the Git view first");
            try git_actions.request(fr, .{ .create_branch = name }, null);
        },
        .git_push => try git_actions.request(fr, .push, null),
        .git_pull => try git_actions.request(fr, .pull, null),
        .git_stash => try git_actions.request(fr, .stash, null),
        .git_stash_pop => try git_actions.request(fr, .stash_pop, null),
    }
}

/// The file of `files` at `path` in one of the groups `wanted`.
fn fileOf(files: []const status.File, path: []const u8, wanted: []const status.Group) ?status.File {
    for (files) |f| if (std.mem.eql(u8, f.path, path) and std.mem.findScalar(status.Group, wanted, f.group) != null) return f;
    return null;
}

const Verb = enum { stage, unstage };

fn groups(fr: *Frame, arena: Allocator, which: []const status.Group, verb: Verb) Allocator.Error!void {
    var paths: std.ArrayList([]const u8) = .empty;
    for (fr.git.status.files) |f| {
        if (std.mem.findScalar(status.Group, which, f.group) == null) continue;
        try paths.appendSlice(arena, try pathsOf(arena, f));
    }
    if (paths.items.len == 0) return fr.setStatus("No file to change");
    try git_actions.request(fr, switch (verb) {
        .stage => .{ .stage = paths.items },
        .unstage => .{ .unstage = paths.items },
    }, null);
}

/// The paths of `f`: a renamed file's old one too.
fn pathsOf(arena: Allocator, f: status.File) Allocator.Error![]const []const u8 {
    if (f.from.len != 0) return arena.dupe([]const u8, &.{ f.path, f.from });
    return arena.dupe([]const u8, &.{f.path});
}

/// The branches as the lister's items, the one checked out saying so.
pub fn branchItems(fr: *Frame, arena: Allocator) Allocator.Error![]const ui.commands.Item {
    var out: std.ArrayList(ui.commands.Item) = .empty;
    for (fr.git_writes.branches) |b| {
        const current = std.mem.eql(u8, b, fr.git.status.branch);
        try out.append(arena, .{ .name = b, .detail = if (current) "checked out" else "", .command = "git_switch_branch", .string = b });
    }
    return out.items;
}
