//! The Git view's changes to the repository (#345, #384): one git command
//! at a time (`project.git.actions`), run in the repository's top folder
//! as the view's reads are. One that loses work (discarding, deleting,
//! a commit left out, a merge or a rebase given up) is asked about first,
//! in the window (`popup.zig`). When one ends, the
//! status is read again and the folder marked stale, and a failure is said
//! in the status bar with the line of git's that says why
//! (`git/failure.zig`), and all git wrote goes to the Output view. The
//! branches are listed for Switch Branch and Delete Branch when their list
//! opens.

const std = @import("std");
const project_mod = @import("../project/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Query = project_mod.git.Query;
const actions = project_mod.git.actions;
const Action = actions.Action;
const branches = project_mod.git.branches;

pub const Writes = struct {
    gpa: Allocator,
    query: ?Query = null,
    /// What runs, as `Action.doing` says it.
    doing: []const u8 = "",
    /// The action asked about until it is answered; its strings in `asked_arena`.
    asking: ?Action = null,
    question: []const u8 = "",
    detail: []const u8 = "",
    /// What goes on git's standard input for it: a hunk's patch.
    asked_input: ?[]const u8 = null,
    asked_arena: std.heap.ArenaAllocator,
    /// Count the commits made or given up, and the branches made, for
    /// the view to empty its fields.
    messages_done: u64 = 0,
    branches_made: u64 = 0,
    /// What the action running does.
    running: std.meta.Tag(Action) = .stage,
    /// Counts the actions that ended, for tests.
    done: u64 = 0,
    /// The command running, for the Output view.
    command: std.ArrayList(u8) = .empty,
    /// The branch being deleted, to ask again where git refuses.
    deleting: std.ArrayList(u8) = .empty,
    /// The branches, as last listed; in `branch_arena`.
    branches: []const branches.Branch = &.{},
    branch_query: ?Query = null,
    branch_arena: std.heap.ArenaAllocator,

    pub fn init(gpa: Allocator) Writes {
        return .{ .gpa = gpa, .asked_arena = .init(gpa), .branch_arena = .init(gpa) };
    }

    pub fn deinit(self: *Writes) void {
        if (self.query) |*q| q.deinit();
        if (self.branch_query) |*q| q.deinit();
        self.command.deinit(self.gpa);
        self.deleting.deinit(self.gpa);
        self.asked_arena.deinit();
        self.branch_arena.deinit();
    }

    pub fn busy(self: *const Writes) bool {
        return self.query != null;
    }
};

/// What the popup says under a question.
const lost = "What is given up cannot be got back from git.";

/// Runs `action`, with `input` on git's standard input (a commit's
/// message), or asks about it first if it loses work.
pub fn request(fr: *Frame, action: Action, input: ?[]const u8) Allocator.Error!void {
    const w = &fr.git_writes;
    if (!action.loses()) return start(fr, action, input);
    _ = w.asked_arena.reset(.retain_capacity);
    const a = w.asked_arena.allocator();
    w.asked_input = if (input) |i| try a.dupe(u8, i) else null;
    w.detail = lost;
    const paths = switch (action) {
        .discard, .delete => |p| p,
        .discard_hunk => {
            w.asking = .discard_hunk;
            w.question = "Discard this hunk's changes?";
            return;
        },
        .abort => |k| {
            w.asking = action;
            w.question = try a.print("Abort the {s}?", .{k.command()});
            w.detail = if (k == .merge)
                "The files go back to how they were before it, and what was resolved is lost."
            else
                "The branch and the files go back to how they were before it, and what was resolved is lost.";
            return;
        },
        .skip => |k| {
            w.asking = action;
            w.question = "Skip this commit?";
            w.detail = try a.print("The {s} goes on without it, and what was resolved for it is lost.", .{k.command()});
            return;
        },
        .delete_branch => |b| {
            w.asking = .{ .delete_branch = try a.dupe(u8, b) };
            w.question = try a.print("Delete the branch {s}?", .{b});
            w.detail = "Only here: a remote's branch stays. If it has commits no other branch has, you are asked again.";
            return;
        },
        .delete_unmerged_branch => |b| {
            w.asking = .{ .delete_unmerged_branch = try a.dupe(u8, b) };
            w.question = try a.print("{s} is not fully merged. Delete it anyway?", .{b});
            w.detail = "Commits that are on no other branch are lost with it.";
            return;
        },
        .delete_remote_branch => |b| {
            w.asking = .{ .delete_remote_branch = .{ .remote = try a.dupe(u8, b.remote), .name = try a.dupe(u8, b.name) } };
            w.question = try a.print("Delete the branch {s} on {s}?", .{ b.name, b.remote });
            w.detail = "It is deleted for everyone who uses the remote. A local branch of its name stays.";
            return;
        },
        else => unreachable,
    };
    const copy = try a.alloc([]const u8, paths.len);
    for (copy, paths) |*c, p| c.* = try a.dupe(u8, p);
    const what = if (paths.len == 1) std.Io.Dir.path.basenamePosix(copy[0]) else try a.print("{d} files", .{paths.len});
    w.asking = if (action == .discard) .{ .discard = copy } else .{ .delete = copy };
    w.question = if (action == .discard) try a.print("Discard the changes to {s}?", .{what}) else try a.print("Delete {s}?", .{what});
}

/// The answer to the question asked: runs the action on Yes.
pub fn answer(fr: *Frame, yes: bool) Allocator.Error!void {
    const w = &fr.git_writes;
    const action = w.asking orelse return;
    w.asking = null;
    if (yes) try start(fr, action, w.asked_input);
}

fn start(fr: *Frame, action: Action, input: ?[]const u8) Allocator.Error!void {
    const w = &fr.git_writes;
    const g = &fr.git;
    const io = fr.io orelse return;
    if (w.busy()) return fr.setStatus("git is still busy with the last change");
    if (g.state != .read or g.top.items.len == 0) return fr.setStatus("The Git view has not read the repository yet");
    var arena_state: std.heap.ArenaAllocator = .init(w.gpa);
    defer arena_state.deinit();
    const repo: actions.Repo = .{ .has_commits = g.status.commit.len != 0, .has_upstream = g.status.upstream.len != 0 };
    const args = try actions.args(arena_state.allocator(), action, repo);
    var options = fr.projects.process_options;
    if (options.env == null) options.env = try actions.environment(arena_state.allocator());
    w.query = Query.startFed(w.gpa, io, g.top.items, args, input, options) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return fr.setStatus("no thread could be started for git"),
    };
    w.command.clearRetainingCapacity();
    try w.command.appendSlice(w.gpa, "git");
    for (args) |a| {
        // the files may be many
        if (std.mem.eql(u8, a, "--")) break;
        try w.command.print(w.gpa, " {s}", .{a});
    }
    w.deleting.clearRetainingCapacity();
    if (action == .delete_branch) try w.deleting.appendSlice(w.gpa, action.delete_branch);
    w.doing = action.doing();
    w.running = action;
    fr.setStatus(w.doing);
}

/// Takes the action that ended and the branches listed.
pub fn poll(fr: *Frame) Allocator.Error!void {
    const w = &fr.git_writes;
    if (w.branch_query) |*q| if (try q.poll()) |outcome| {
        _ = w.branch_arena.reset(.retain_capacity);
        w.branches = &.{};
        switch (outcome) {
            .done => |out| w.branches = try branches.parse(w.branch_arena.allocator(), out),
            .failed, .no_git => {},
        }
        q.deinit();
        w.branch_query = null;
    };
    const q = if (w.query) |*q| q else return;
    const outcome = (try q.poll()) orelse return;
    defer {
        q.deinit();
        w.query = null;
    }
    w.done += 1;
    fr.git.refresh = true;
    fr.projects.markStale();
    var buf: [256]u8 = undefined;
    switch (outcome) {
        .done => {
            switch (w.running) {
                .commit, .commit_under_way, .go_on, .skip, .abort => w.messages_done += 1,
                .create_branch => w.branches_made += 1,
                else => {},
            }
            fr.setStatus(std.fmt.bufPrint(&buf, "{s}: done", .{w.doing}) catch w.doing);
        },
        .failed => |e| {
            const why = project_mod.git.failure.line(e, q.output.items);
            // it went on to another commit, with a message of its own
            if (w.running == .go_on or w.running == .skip) {
                if (std.mem.find(u8, e, "could not apply") != null or std.mem.find(u8, e, "could not revert") != null) w.messages_done += 1;
                if (std.mem.find(u8, q.output.items, ": needs merge") != null or std.mem.find(u8, e, "unmerged files") != null) return fr.setStatus("Resolve and stage the files in conflict first");
            }
            // git says it at length, or not at all
            if (w.running == .commit and e.len == 0 and fr.git.status.count(.staged) == 0) return fr.setStatus("Nothing is staged to commit");
            // its commits are in no other branch git compares it with
            if (w.running == .delete_branch and (std.mem.find(u8, e, "git branch -D") != null or std.mem.find(u8, e, "not fully merged") != null)) return request(fr, .{ .delete_unmerged_branch = w.deleting.items }, null);
            if (why.len == 0) return fr.setStatus("git failed, and did not say why");
            const more = try noteOutput(fr, e, q.output.items);
            const text = try w.gpa.print("git failed{s}: {s}", .{ if (more) " (see Output)" else "", why });
            defer w.gpa.free(text);
            fr.setStatus(text);
        },
        .no_git => fr.setStatus("git could not be started"),
    }
}

/// Puts what git wrote, to standard error and then to standard output, in
/// the Output view, after its command; whether that is more than a line.
fn noteOutput(fr: *Frame, errors: []const u8, output: []const u8) Allocator.Error!bool {
    const gpa = fr.git_writes.gpa;
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    try text.print(gpa, "{s} failed:\n", .{fr.git_writes.command.items});
    var n: usize = 0;
    for ([_][]const u8{ errors, output }) |out| {
        var it = std.mem.tokenizeAny(u8, out, "\r\n");
        while (it.next()) |l| : (n += 1) try text.print(gpa, "{s}\n", .{l});
    }
    try fr.output.note(text.items);
    return n > 1;
}

/// Lists the branches, for Switch Branch and Delete Branch.
pub fn listBranches(fr: *Frame) Allocator.Error!void {
    const w = &fr.git_writes;
    const io = fr.io orelse return;
    if (w.branch_query != null or fr.git.top.items.len == 0) return;
    w.branch_query = Query.start(w.gpa, io, fr.git.top.items, &branches.args, fr.projects.process_options) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => null,
    };
}
