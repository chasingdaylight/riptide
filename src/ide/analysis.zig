//! The static analysis of the project open, run in the background (#37;
//! `project.analysis` has the commands): `zig ast-check` of each open Zig
//! file's text a moment after it last changed, a check build when a Zig
//! file is opened or saved and the build has the check step, and
//! clang-tidy with Clang's analyzer of each C file when it is opened or
//! saved. One process of each kind runs at a time, without a console
//! window, as the build does; their problems join the build's and the
//! servers' (`problems.zig`), those the others already report left out.

const std = @import("std");
const project_mod = @import("../project/__root__.zig");
const clangd_database = @import("clangd_database.zig");
const language_servers = @import("language_servers.zig");
const problem_texts = @import("problem_texts.zig");
const server_setup = @import("server_setup.zig");
const Document = @import("documents.zig").Document;
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Check = project_mod.analysis.Check;
const Problem = project_mod.problems.Problem;
const Process = project_mod.Process;
const Project = project_mod.Project;
const Settings = project_mod.Settings;
const Texts = problem_texts.Texts;
const analysis = project_mod.analysis;
const samePath = project_mod.CompileCommands.samePath;

/// How long a Zig file's text stays unchanged before it is checked.
pub const ast_delay_us = 300_000;

pub const Kind = enum { ast, build, tidy };

const Job = struct {
    process: *Process,
    /// The file checked; empty for the build.
    path: []u8,
    /// The text's version checked (`ast`).
    version: u64,
    /// The texts it reads.
    texts: Texts,
    output: std.ArrayList(u8) = .empty,
    /// Set while clang-tidy is asked for the file's configuration: what
    /// checks the file then (#853).
    next: ?Tidy = null,

    const Tidy = struct {
        arena: std.heap.ArenaAllocator,
        program: []const u8,
        db_dir: []const u8,
        on: analysis.Enabled,
    };
};

const Result = struct {
    arena: std.heap.ArenaAllocator,
    kind: Kind,
    path: []const u8,
    version: u64,
    problems: []const Problem,
    /// The texts they are about.
    texts: Texts,

    fn deinit(self: *Result, gpa: Allocator) void {
        self.texts.deinit(gpa);
        self.arena.deinit();
    }
};

/// An open file as last seen.
const Seen = struct {
    path: []u8,
    version: u64,
    saves: u64,
    changed_us: i64,
};

pub const Analysis = struct {
    gpa: Allocator,
    /// The project's folder, absolute, the results are of.
    root: []u8 = &.{},
    jobs: std.EnumArray(Kind, ?Job) = .initFill(null),
    results: std.ArrayList(Result) = .empty,
    seen: std.ArrayList(Seen) = .empty,
    build_wanted: bool = false,
    /// The C files to check, absolute.
    tidy_wanted: std.ArrayList([]u8) = .empty,
    /// Counts the changes of `results`, for the problems list.
    version: u64 = 0,
    /// Whether the status bar said clang-tidy could not be started.
    told: bool = false,
    /// The program run where the project names none; the tests name one that
    /// `PATH` has not.
    tidy_name: []const u8 = analysis.default_clang_tidy,
    /// Whether `tidy_name` could not be started, so that an installed
    /// package's clang-tidy is run (#819).
    tidy_missing: bool = false,
    /// Whether a package had one in the last frame.
    tidy_packaged: bool = false,
    /// When a frame is wanted for a check waiting to start, in microseconds
    /// from now (`Frame.build` asks for it).
    redraw_in_us: ?u64 = null,
    /// Whether it runs at all; the tests of other parts turn it off, so that
    /// its processes and problems do not race with theirs.
    on: bool = true,

    pub fn init(gpa: Allocator) Analysis {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *Analysis) void {
        self.reset();
        self.results.deinit(self.gpa);
        self.seen.deinit(self.gpa);
        self.tidy_wanted.deinit(self.gpa);
    }

    /// Stops the jobs and forgets everything.
    fn reset(self: *Analysis) void {
        for (std.enums.values(Kind)) |k| self.stopJob(k);
        for (self.results.items) |*r| r.deinit(self.gpa);
        self.results.clearRetainingCapacity();
        for (self.seen.items) |s| self.gpa.free(s.path);
        self.seen.clearRetainingCapacity();
        for (self.tidy_wanted.items) |p| self.gpa.free(p);
        self.tidy_wanted.clearRetainingCapacity();
        self.gpa.free(self.root);
        self.root = &.{};
        self.build_wanted = false;
        self.told = false;
        self.tidy_missing = false;
        self.version += 1;
    }

    fn stopJob(self: *Analysis, kind: Kind) void {
        const slot = self.jobs.getPtr(kind);
        var j = slot.* orelse return;
        j.process.finish();
        j.output.deinit(self.gpa);
        if (j.next) |*n| n.arena.deinit();
        j.texts.deinit(self.gpa);
        self.gpa.free(j.path);
        slot.* = null;
    }

    /// Stops clang-tidy, whose file is checked again.
    pub fn stopTidy(self: *Analysis) Allocator.Error!void {
        const j = self.jobs.get(.tidy) orelse return;
        try wanted(self, .c, j.path);
        self.stopJob(.tidy);
    }

    /// Keeps the problems `j`'s output reports as the result of `kind`, in
    /// place of the last for its file, with the texts it read.
    fn keep(self: *Analysis, kind: Kind, j: *Job, source: []const u8) Allocator.Error!void {
        var arena: std.heap.ArenaAllocator = .init(self.gpa);
        errdefer arena.deinit();
        const a = arena.allocator();
        const own_path = try a.dupe(u8, j.path);
        const found = try analysis.parse(a, j.output.items, self.root, own_path, source);
        self.drop(kind, j.path);
        try self.results.append(self.gpa, .{ .arena = arena, .kind = kind, .path = own_path, .version = j.version, .problems = found, .texts = j.texts });
        j.texts = .{};
        self.version += 1;
    }

    /// Forgets the result of `kind` for `path`.
    fn drop(self: *Analysis, kind: Kind, path: []const u8) void {
        for (self.results.items, 0..) |*r, i| if (r.kind == kind and std.mem.eql(u8, r.path, path)) {
            r.deinit(self.gpa);
            _ = self.results.orderedRemove(i);
            self.version += 1;
            return;
        };
    }

    fn resultOf(self: *const Analysis, kind: Kind, path: []const u8) ?*const Result {
        for (self.results.items) |*r| if (r.kind == kind and std.mem.eql(u8, r.path, path)) return r;
        return null;
    }

    /// The problems found, appended to `out` in `arena`, but those `out`
    /// has already at the same place with the same message (a check build's
    /// and the build's, ast-check's and the server's, and the compiler's
    /// errors, which clang-tidy always gives), each where `follower` finds
    /// its text now.
    pub fn appendProblems(self: *const Analysis, arena: Allocator, out: *std.ArrayList(Problem), follower: *problem_texts.Follower) Allocator.Error!void {
        for (self.results.items) |*r| for (r.problems) |was| {
            const p = try follower.follow(&r.texts, was);
            const message = withoutError(p.message);
            const known = for (out.items) |q| {
                if (q.line == p.line and q.column == p.column and std.ascii.eqlIgnoreCase(q.message, message) and samePath(q.path, p.path)) break true;
            } else false;
            if (known) continue;
            var copy = p;
            copy.path = try arena.dupe(u8, p.path);
            copy.message = try arena.dupe(u8, p.message);
            try out.append(arena, copy);
        };
    }
};

/// `message` without the name clang-tidy gives a compiler's error.
fn withoutError(message: []const u8) []const u8 {
    return message[0 .. std.mem.findLast(u8, message, " [clang-diagnostic-") orelse message.len];
}

/// Takes what the checks found, notes the open files' changes and saves,
/// and starts the checks they call for; `arena` holds the frame's scratch.
pub fn poll(fr: *Frame, arena: Allocator) Allocator.Error!void {
    const self = &fr.analysis;
    if (!self.on) return;
    self.redraw_in_us = null;
    const io = fr.io orelse return;
    const p = if (fr.projects.current) |*p| p else {
        if (self.root.len != 0) self.reset();
        return;
    };
    const root = try fr.projects.absolute(arena, io, p.root);
    if (!std.mem.eql(u8, root, self.root)) {
        self.reset();
        self.root = try self.gpa.dupe(u8, root);
    }
    const on = p.settings.analysis;
    try takeJobs(fr, self, arena, p);
    try seePackage(fr, self, arena, io);
    // what was turned off goes
    for (std.enums.values(Kind)) |k| if (!kindOn(k, on)) {
        self.stopJob(k);
        var i = self.results.items.len;
        while (i > 0) {
            i -= 1;
            if (self.results.items[i].kind != k) continue;
            var r = self.results.orderedRemove(i);
            r.deinit(self.gpa);
            self.version += 1;
        }
    };
    const now = Io.Clock.awake.now(io).toMicroseconds();
    try see(fr, self, arena, io, now);
    try startAst(fr, self, arena, io, p, now);
    if (on.contains(.check_build) and self.build_wanted and self.jobs.get(.build) == null) try startBuild(fr, self, arena, p);
    if (kindOn(.tidy, on) and self.jobs.get(.tidy) == null and self.tidy_wanted.items.len != 0) try startTidy(fr, self, arena, io, p);
}

fn kindOn(kind: Kind, on: analysis.Enabled) bool {
    return switch (kind) {
        .ast => on.contains(.ast_check),
        .build => on.contains(.check_build),
        .tidy => on.contains(.clang_tidy) or on.contains(.clang_analyzer),
    };
}

/// Takes the output of the jobs, and the results of those that ended.
fn takeJobs(fr: *Frame, self: *Analysis, arena: Allocator, p: *const Project) Allocator.Error!void {
    for (std.enums.values(Kind)) |k| {
        const j = if (self.jobs.getPtr(k).*) |*j| j else continue;
        const end = try j.process.take(self.gpa, &j.output) orelse continue;
        if (end == .failed and k == .tidy) {
            if (p.settings.clang_tidy_program.len == 0 and !self.tidy_missing) {
                self.tidy_missing = true;
                // a package's is tried next, once no job changes them
                if (fr.packages.job != null or try fr.packages.clangTidy(arena) != null) {
                    try self.stopTidy();
                    continue;
                }
            }
            if (!self.told) {
                self.told = true;
                fr.setStatus("clang-tidy could not be started: install its package in the Packages view, set clang_tidy_program in default.riptide_project, or turn clang_tidy and clang_analyzer off there");
            }
        }
        if (j.next != null and end != .failed and end != .stopped) {
            try checkTidy(fr, self, arena, j);
            continue;
        }
        // one that could not start is not tried again until its file changes
        switch (end) {
            .failed, .exited, .killed => try self.keep(k, j, switch (k) {
                .ast => analysis.sourceName(.ast_check),
                .build => analysis.sourceName(.check_build),
                .tidy => analysis.sourceName(.clang_tidy),
            }),
            .stopped => {},
        }
        self.stopJob(k);
    }
}

/// Checks the open C files when a package's clang-tidy came and is what runs.
fn seePackage(fr: *Frame, self: *Analysis, arena: Allocator, io: Io) Allocator.Error!void {
    const was = self.tidy_packaged;
    self.tidy_packaged = try fr.packages.clangTidy(arena) != null;
    if (was or !self.tidy_packaged or !self.tidy_missing) return;
    self.told = false;
    for (fr.documents.list.items) |d| {
        if (language_servers.languageOf(d.path) == .c) try wanted(self, .c, try fr.projects.absolute(arena, io, d.path));
    }
}

/// Notes the open files' changes and saves, and what they call for.
fn see(fr: *Frame, self: *Analysis, arena: Allocator, io: Io, now: i64) Allocator.Error!void {
    var open: std.ArrayList([]const u8) = .empty;
    for (fr.documents.list.items) |d| {
        const lang = language_servers.languageOf(d.path) orelse continue;
        const path = try fr.projects.absolute(arena, io, d.path);
        try open.append(arena, path);
        const s = for (self.seen.items) |*s| {
            if (std.mem.eql(u8, s.path, path)) break s;
        } else s: {
            try self.seen.append(self.gpa, .{ .path = try self.gpa.dupe(u8, path), .version = d.buf.version, .saves = d.saves, .changed_us = now });
            // the files are as it is now, until it is edited
            for (self.results.items) |*r| if (r.kind != .ast) try r.texts.addOpen(self.gpa, fr);
            for ([_]Kind{ .build, .tidy }) |k| if (self.jobs.getPtr(k).*) |*j| try j.texts.addOpen(self.gpa, fr);
            try wanted(self, lang, path);
            break :s null;
        };
        const known = s orelse continue;
        if (known.version != d.buf.version) {
            known.version = d.buf.version;
            known.changed_us = now;
        }
        if (known.saves != d.saves) {
            known.saves = d.saves;
            try wanted(self, lang, path);
        }
    }
    // the closed files' texts are not checked
    var i = self.seen.items.len;
    while (i > 0) {
        i -= 1;
        const path = self.seen.items[i].path;
        const still = for (open.items) |o| {
            if (std.mem.eql(u8, o, path)) break true;
        } else false;
        if (still) continue;
        self.drop(.ast, path);
        self.gpa.free(path);
        _ = self.seen.orderedRemove(i);
    }
}

/// What a Zig or C file opened or saved calls for.
fn wanted(self: *Analysis, lang: Settings.Language, path: []const u8) Allocator.Error!void {
    switch (lang) {
        .zig => self.build_wanted = true,
        .c => {
            for (self.tidy_wanted.items) |w| if (std.mem.eql(u8, w, path)) return;
            try self.tidy_wanted.append(self.gpa, try self.gpa.dupe(u8, path));
        },
    }
}

/// Starts `argv` as the job of `kind`, for `path`; for `edited`, its text
/// as it is, `input`, on the standard input, else for the files saved.
fn startJob(fr: *Frame, self: *Analysis, kind: Kind, argv: []const []const u8, path: []const u8, edited: ?*const Document, input: ?[]const u8) Allocator.Error!void {
    var o = fr.projects.process_options;
    o.cwd = self.root;
    o.input = input != null;
    o.split_errors = false;
    const process = Process.start(self.gpa, fr.io orelse return, argv, o) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        // tried again at the next change
        else => return,
    };
    errdefer process.finish();
    if (input) |text| {
        try process.write(text);
        process.closeInput();
    }
    var texts: Texts = .{};
    errdefer texts.deinit(self.gpa);
    if (edited) |d| try texts.addNow(self.gpa, fr, d) else try texts.addOpen(self.gpa, fr);
    self.jobs.set(kind, .{ .process = process, .path = try self.gpa.dupe(u8, path), .version = if (edited) |d| d.buf.version else 0, .texts = texts });
}

/// Checks the first open Zig file whose text changed since it was last
/// checked, once it has been unchanged for `ast_delay_us`.
fn startAst(fr: *Frame, self: *Analysis, arena: Allocator, io: Io, p: *const Project, now: i64) Allocator.Error!void {
    if (!p.settings.analysis.contains(.ast_check) or self.jobs.get(.ast) != null) return;
    for (fr.documents.list.items) |d| {
        if (language_servers.languageOf(d.path) != .zig or d.buf.len() > language_servers.max_bytes) continue;
        const path = try fr.projects.absolute(arena, io, d.path);
        if (self.resultOf(.ast, path)) |r| if (r.version == d.buf.version) continue;
        const s = for (self.seen.items) |s| {
            if (std.mem.eql(u8, s.path, path)) break s;
        } else continue;
        const waited = now - s.changed_us;
        if (waited < ast_delay_us) {
            const us: u64 = @intCast(ast_delay_us - waited);
            self.redraw_in_us = @min(us, self.redraw_in_us orelse us);
            continue;
        }
        const text = try d.buf.slice(arena, .{ .min = 0, .max = d.buf.len() });
        return startJob(fr, self, .ast, try analysis.astCheckArgs(arena, p.zig()), path, d, text);
    }
}

/// Starts the check build once the build's steps are known, if it has the
/// check step.
fn startBuild(fr: *Frame, self: *Analysis, arena: Allocator, p: *const Project) Allocator.Error!void {
    const step = if (p.settings.check_step.len != 0) p.settings.check_step else analysis.default_check_step;
    switch (p.steps) {
        .listing => return,
        .none, .failed => {
            self.build_wanted = false;
            return;
        },
        .listed => |list| {
            self.build_wanted = false;
            for (list) |s| if (std.mem.eql(u8, s.name, step)) {
                return startJob(fr, self, .build, try analysis.checkBuildArgs(arena, p.zig(), step), "", null, null);
            };
        },
    }
}

/// Checks the first C file waiting, with the project's clang-tidy, else the
/// one on `PATH`, else an installed package's.
fn startTidy(fr: *Frame, self: *Analysis, arena: Allocator, io: Io, p: *const Project) Allocator.Error!void {
    const own = p.settings.clang_tidy_program;
    const use_package = own.len == 0 and self.tidy_missing;
    if (use_package and fr.packages.job != null) return;
    // clangd's, which waits for Zig to say where its headers are
    const db_dir = if (p.compile_commands != null) try clangd_database.poll(fr, arena, io, p, self.root) orelse return else "";
    const path = self.tidy_wanted.orderedRemove(0);
    defer self.gpa.free(path);
    const packaged = if (use_package) try fr.packages.clangTidy(arena) else null;
    const program = packaged orelse try server_setup.programPath(arena, if (own.len != 0) own else self.tidy_name, self.root);
    // clangd runs clang-tidy itself, but not the analyzer (#489)
    var on = p.settings.analysis;
    if (fr.servers.runs(.c)) on.remove(.clang_tidy);
    const argv = try analysis.tidyArgs(arena, program, path, db_dir, on, &.{}) orelse return self.drop(.tidy, path);
    if (!on.contains(.clang_analyzer)) return startJob(fr, self, .tidy, argv, path, null, null);
    // the analyzer's checks are named, but those the project's file turns off
    var kept: std.heap.ArenaAllocator = .init(self.gpa);
    errdefer kept.deinit();
    const next_program = try kept.allocator().dupe(u8, program);
    const next_dir = try kept.allocator().dupe(u8, db_dir);
    try startJob(fr, self, .tidy, try analysis.tidyConfigArgs(arena, program, path, db_dir), path, null, null);
    if (self.jobs.getPtr(.tidy).*) |*j| {
        j.next = .{ .arena = kept, .program = next_program, .db_dir = next_dir, .on = on };
    } else kept.deinit();
}

/// Checks the file of `j`, which gave its configuration, in its place.
fn checkTidy(fr: *Frame, self: *Analysis, arena: Allocator, j: *Job) Allocator.Error!void {
    const next = j.next orelse return;
    const path = try arena.dupe(u8, j.path);
    const own = try analysis.checksOf(arena, j.output.items);
    const argv = try analysis.tidyArgs(arena, try arena.dupe(u8, next.program), path, try arena.dupe(u8, next.db_dir), next.on, own);
    self.stopJob(.tidy);
    try startJob(fr, self, .tidy, argv orelse return, path, null, null);
}
