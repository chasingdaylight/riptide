//! The Git view's changes to the repository (#345, #384): one git command
//! at a time (`project.git.actions`), run in the repository's top folder
//! as the view's reads are. One that loses work (discarding, deleting) is
//! asked about first, in the window (`popup.zig`). When one ends, the
//! status is read again and the folder marked stale, and a failure is said
//! in the status bar with the line of git's that says why
//! (`git/failure.zig`). The local branches are listed
//! for Switch Branch when its list opens.

const std = @import("std");
const project_mod = @import("../project/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Query = project_mod.git.Query;
const actions = project_mod.git.actions;
const Action = actions.Action;

pub const Writes = struct {
    gpa: Allocator,
    query: ?Query = null,
    /// What runs, as `Action.doing` says it.
    doing: []const u8 = "",
    /// The action asked about until it is answered; its strings in `asked_arena`.
    asking: ?Action = null,
    question: []const u8 = "",
    /// What goes on git's standard input for it: a hunk's patch.
    asked_input: ?[]const u8 = null,
    asked_arena: std.heap.ArenaAllocator,
    /// Count the commits and branches made, for the view to empty its fields.
    commits: u64 = 0,
    branches_made: u64 = 0,
    /// What the action running does.
    running: std.meta.Tag(Action) = .stage,
    /// Counts the actions that ended, for tests.
    done: u64 = 0,
    /// The local branches, as last listed; in `branch_arena`.
    branches: []const []const u8 = &.{},
    branch_query: ?Query = null,
    branch_arena: std.heap.ArenaAllocator,

    pub fn init(gpa: Allocator) Writes {
        return .{ .gpa = gpa, .asked_arena = .init(gpa), .branch_arena = .init(gpa) };
    }

    pub fn deinit(self: *Writes) void {
        if (self.query) |*q| q.deinit();
        if (self.branch_query) |*q| q.deinit();
        self.asked_arena.deinit();
        self.branch_arena.deinit();
    }

    pub fn busy(self: *const Writes) bool {
        return self.query != null;
    }
};

/// Runs `action`, with `input` on git's standard input (a commit's
/// message), or asks about it first if it loses work.
pub fn request(fr: *Frame, action: Action, input: ?[]const u8) Allocator.Error!void {
    const w = &fr.git_writes;
    if (!action.loses()) return start(fr, action, input);
    _ = w.asked_arena.reset(.retain_capacity);
    const a = w.asked_arena.allocator();
    w.asked_input = if (input) |i| try a.dupe(u8, i) else null;
    const paths = switch (action) {
        .discard, .delete => |p| p,
        .discard_hunk => {
            w.asking = .discard_hunk;
            w.question = "Discard this hunk's changes?";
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
    w.query = Query.startFed(w.gpa, io, g.top.items, args, input, fr.projects.process_options) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return fr.setStatus("no thread could be started for git"),
    };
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
            .done => |out| w.branches = try lines(w.branch_arena.allocator(), out),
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
                .commit => w.commits += 1,
                .create_branch => w.branches_made += 1,
                else => {},
            }
            fr.setStatus(std.fmt.bufPrint(&buf, "{s}: done", .{w.doing}) catch w.doing);
        },
        .failed => |e| {
            const why = project_mod.git.failure.line(e, q.output.items);
            // git says it at length, or not at all
            if (w.running == .commit and e.len == 0 and fr.git.status.count(.staged) == 0) return fr.setStatus("Nothing is staged to commit");
            if (why.len == 0) return fr.setStatus("git failed, and did not say why");
            const text = try w.gpa.print("git failed: {s}", .{why});
            defer w.gpa.free(text);
            fr.setStatus(text);
        },
        .no_git => fr.setStatus("git could not be started"),
    }
}

/// Lists the local branches, for Switch Branch.
pub fn listBranches(fr: *Frame) Allocator.Error!void {
    const w = &fr.git_writes;
    const io = fr.io orelse return;
    if (w.branch_query != null or fr.git.top.items.len == 0) return;
    w.branch_query = Query.start(w.gpa, io, fr.git.top.items, &actions.branches_args, fr.projects.process_options) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => null,
    };
}

fn lines(arena: Allocator, out: []const u8) Allocator.Error![]const []const u8 {
    var list: std.ArrayList([]const u8) = .empty;
    var it = std.mem.tokenizeAny(u8, out, "\r\n");
    while (it.next()) |l| try list.append(arena, try arena.dupe(u8, l));
    return list.items;
}
