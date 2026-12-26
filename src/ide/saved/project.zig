//! The project open as plain data, for the interface's next code to open
//! it from again (#787): its folder, which folders of its tree are open,
//! its build's steps, and what the last run of the build and of its tests
//! wrote. Its files and compilation database are read again. A process that
//! runs is not part of the text.

const std = @import("std");
const project_mod = @import("../../project/__root__.zig");
const projects_mod = @import("../projects.zig");
const own = @import("own.zig").own;

const Allocator = std.mem.Allocator;
const Process = project_mod.Process;
const Problem = project_mod.problems.Problem;
const test_results = project_mod.test_results;

/// `project.Build`.
pub const Build = struct {
    kind: project_mod.Build.Kind = .build,
    argv: []const []const u8 = &.{},
    output: []const u8 = "",
    parsed: usize = 0,
    end: ?Process.End = null,
    root: []const u8 = "",
    found: []const Problem = &.{},
    runs: u64 = 0,
    tests: test_results.Results = .{},
    tests_seen: u64 = 0,
    tests_ended: u64 = 0,

    /// `b` as data; its lists and strings are its own.
    pub fn take(b: *const project_mod.Build) Build {
        return .{
            .kind = b.kind,
            .argv = b.argv,
            .output = b.output.items,
            .parsed = b.parsed,
            .end = b.end,
            .root = b.root,
            .found = b.found.items,
            .runs = b.runs,
            .tests = b.tests,
            .tests_seen = b.tests_seen,
            .tests_ended = b.tests_ended,
        };
    }

    /// Fills `b`, which has run nothing.
    pub fn put(self: *const Build, b: *project_mod.Build) Allocator.Error!void {
        const run = b.run_arena.allocator();
        b.kind = self.kind;
        b.argv = try own(run, self.argv);
        b.root = try run.dupe(u8, self.root);
        b.end = try own(run, self.end);
        try b.output.appendSlice(b.gpa, self.output);
        b.parsed = @min(self.parsed, self.output.len);
        const a = b.arena.allocator();
        try b.found.appendSlice(a, try own(a, self.found));
        b.runs = self.runs;
        b.tests = try own(b.tests_arena.allocator(), self.tests);
        b.tests_seen = self.tests_seen;
        b.tests_ended = self.tests_ended;
    }
};

/// `project.Project`.
pub const Project = struct {
    root: []const u8 = "",
    /// Whether it was opened by name.
    named: bool = false,
    /// The text of its settings file as it would be written: it may not have been.
    settings: []const u8 = "",
    folders: []const project_mod.Tree.Folder = &.{},
    steps: project_mod.Project.Steps = .none,
    /// What the steps' listing going on wrote.
    listing_output: []const u8 = "",
    stales: u64 = 0,
    commands_read_at: u64 = 0,
    build: Build = .{},
};

/// The project open, in `arena`, its strings its own; null for none.
pub fn take(arena: Allocator, projects: *const projects_mod.Projects) Allocator.Error!?Project {
    const p = if (projects.current) |*p| p else return null;
    return .{
        .root = p.root,
        .named = projects.named,
        .settings = try p.settings.write(arena),
        .folders = try p.tree.folders(arena),
        .steps = p.steps,
        .listing_output = p.listing_output.items,
        .stales = p.stales,
        .commands_read_at = p.commands_read_at,
        .build = .take(&p.build),
    };
}

/// Opens `saved` in `projects`, in place of the one there.
pub fn make(saved: *const Project, io: std.Io, projects: *projects_mod.Projects) Allocator.Error!void {
    var p: project_mod.Project = try .open(projects.gpa, io, saved.root);
    errdefer p.deinit();
    const settings: project_mod.Settings = try .read(projects.gpa, saved.settings);
    p.settings.deinit();
    p.settings = settings;
    try p.tree.restore(saved.folders);
    p.steps = try own(p.steps_arena.allocator(), saved.steps);
    try p.listing_output.appendSlice(p.gpa, saved.listing_output);
    p.stales = saved.stales;
    p.commands_read_at = saved.commands_read_at;
    try saved.build.put(&p.build);
    if (projects.current) |*old| old.deinit();
    projects.current = p;
    projects.named = saved.named;
}
