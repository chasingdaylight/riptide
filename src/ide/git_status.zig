//! The project's git status for the Git view (#342): the repository's top
//! folder asked of git once per project (`rev-parse --show-toplevel`), then
//! the status, read again while a Git tab is shown and the folder was
//! marked stale since (a file written, the window activated) or Refresh
//! asked for it. One query runs at a time; nothing is done without git.

const std = @import("std");
const project_mod = @import("../project/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Query = project_mod.git.Query;
const status = project_mod.git.status;

pub const State = enum {
    /// Nothing asked yet, or the project changed.
    unknown,
    reading,
    /// `status` holds the last read.
    read,
    /// The project's folder is in no repository.
    no_repository,
    no_git,
    failed,
};

pub const Git = struct {
    gpa: Allocator,
    state: State = .unknown,
    /// The project's folder the rest is for.
    root: std.ArrayList(u8) = .empty,
    /// The repository's top folder, with the platform's separators.
    top: std.ArrayList(u8) = .empty,
    query: ?Query = null,
    /// Whether `query` asks for the top folder.
    asking_top: bool = false,
    arena: std.heap.ArenaAllocator,
    status: status.Status = .{},
    /// Why it failed: git's message.
    message: []const u8 = "",
    /// The project's `stales` when last read.
    stales: u64 = 0,
    /// Set by Refresh and by a Git tab shown: read when stale.
    wanted: bool = false,
    refresh: bool = false,
    /// Counts the reads, for tests and views.
    reads: u64 = 0,

    pub fn init(gpa: Allocator) Git {
        return .{ .gpa = gpa, .arena = .init(gpa) };
    }

    pub fn deinit(self: *Git) void {
        if (self.query) |*q| q.deinit();
        self.root.deinit(self.gpa);
        self.top.deinit(self.gpa);
        self.arena.deinit();
    }

    fn forget(self: *Git) void {
        if (self.query) |*q| q.deinit();
        self.query = null;
        self.state = .unknown;
        self.top.clearRetainingCapacity();
        self.status = .{};
        self.message = "";
        _ = self.arena.reset(.retain_capacity);
    }
};

/// Starts a read where one is wanted and due, and takes the one that ended.
pub fn poll(fr: *Frame, arena: Allocator) Allocator.Error!void {
    const g = &fr.git;
    const io = fr.io orelse return;
    const p = if (fr.projects.current) |*p| p else {
        if (g.root.items.len != 0) {
            g.forget();
            g.root.clearRetainingCapacity();
        }
        return;
    };
    const root = try fr.projects.absolute(arena, io, p.root);
    if (!std.mem.eql(u8, g.root.items, root)) {
        g.forget();
        g.root.clearRetainingCapacity();
        try g.root.appendSlice(g.gpa, root);
    }
    if (g.query) |*q| {
        const outcome = (try q.poll()) orelse return;
        return take(g, q, outcome);
    }
    const wanted = g.wanted;
    g.wanted = false;
    if (!wanted and !g.refresh) return;
    const due = g.refresh or g.state == .unknown or (p.stales != g.stales and g.state != .no_git);
    if (!due) return;
    g.refresh = false;
    g.stales = p.stales;
    const asking_top = g.top.items.len == 0;
    const args: []const []const u8 = if (asking_top) &.{ "rev-parse", "--show-toplevel" } else &status.args;
    const folder = if (asking_top) g.root.items else g.top.items;
    g.query = Query.start(g.gpa, io, folder, args, fr.projects.process_options) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            g.state = .failed;
            g.message = "no thread could be started for git";
            return;
        },
    };
    g.asking_top = asking_top;
    if (g.state != .read) g.state = .reading;
}

fn take(g: *Git, q: *Query, outcome: Query.Outcome) Allocator.Error!void {
    defer {
        q.deinit();
        g.query = null;
    }
    switch (outcome) {
        .no_git => {
            g.state = .no_git;
            return;
        },
        .failed => |e| {
            _ = g.arena.reset(.retain_capacity);
            g.status = .{};
            g.message = try g.arena.allocator().dupe(u8, std.mem.trim(u8, e, " \r\n"));
            // git says so when the folder is in no repository
            g.state = if (g.asking_top and std.mem.find(u8, e, "not a git repository") != null) .no_repository else .failed;
            return;
        },
        .done => |out| {
            if (g.asking_top) {
                const top = std.mem.trim(u8, out, " \r\n");
                g.top.clearRetainingCapacity();
                for (top) |c| try g.top.append(g.gpa, if (c == '/') std.Io.Dir.path.sep else c);
                // the status at once, as the top was asked for it
                g.refresh = true;
                return;
            }
            _ = g.arena.reset(.retain_capacity);
            g.message = "";
            g.status = status.parse(g.arena.allocator(), out) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.Malformed => {
                    g.status = .{};
                    g.state = .failed;
                    g.message = "git's status could not be read";
                    return;
                },
            };
            g.state = .read;
            g.reads += 1;
        },
    }
}

/// The absolute path of `f`, in `arena`.
pub fn pathOf(fr: *const Frame, arena: Allocator, f: status.File) Allocator.Error![]const u8 {
    const rel = try arena.dupe(u8, f.path);
    for (rel) |*c| if (c.* == '/') {
        c.* = std.Io.Dir.path.sep;
    };
    return std.Io.Dir.path.join(arena, &.{ fr.git.top.items, rel });
}
