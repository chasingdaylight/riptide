//! The project `riptide ui` has open: the working folder until a folder is
//! opened (`open_project`, or `riptide FOLDER`); and the projects opened
//! last, which the user file keeps as the RAD Debugger's keeps its
//! `recent_project`s, the latest first, 32 at most (`RecordProjectInUser`
//! in `rd_frame`, `src/raddbg/raddbg_core.c`, commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools).

const std = @import("std");
const metadesk = @import("rstd").metadesk;
const project_mod = @import("../project/__root__.zig");
const Saver = @import("../saving/Saver.zig");
const settings_text = @import("settings_text.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Node = metadesk.Node;
const Process = project_mod.Process;
const Project = project_mod.Project;

pub const max_recent = 32;

pub const OpenError = Allocator.Error || std.Thread.SpawnError || error{FolderNotFound};

pub const Projects = struct {
    gpa: Allocator,
    current: ?Project = null,
    /// Whether the current one was opened by name, and is recent.
    named: bool = false,
    /// The folders of the projects opened last, the latest first.
    recent: std.ArrayList([]const u8) = .empty,
    /// What the processes run for a project are given: the window's.
    process_options: Process.Options = .{},
    /// The working folder, read when first asked for.
    cwd: ?[:0]const u8 = null,
    saver: Saver = .{},

    pub fn init(gpa: Allocator) Projects {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *Projects) void {
        if (self.current) |*p| p.deinit();
        if (self.cwd) |c| self.gpa.free(c);
        for (self.recent.items) |r| self.gpa.free(r);
        self.recent.deinit(self.gpa);
    }

    /// The project open: the working folder's when none was opened, its
    /// paths resolved against that folder.
    pub fn get(self: *Projects, io: Io) Allocator.Error!*Project {
        if (self.current == null) self.current = try self.read(io, try self.workingFolder(io));
        // zwanzig-disable-next-line optional-unwrap -- set just above
        return &self.current.?;
    }

    /// The project in `root`, after a save of its settings that did not end
    /// is finished.
    pub fn read(self: *const Projects, io: Io, root: []const u8) Allocator.Error!Project {
        const file = try project_mod.Tree.join(self.gpa, root, project_mod.Settings.file_name);
        defer self.gpa.free(file);
        try self.saver.finish(self.gpa, io, file);
        var p: Project = try .open(self.gpa, io, root);
        p.saver = self.saver;
        return p;
    }

    /// The working folder, read once; empty if it cannot be read.
    fn workingFolder(self: *Projects, io: Io) Allocator.Error![]const u8 {
        if (self.cwd == null) self.cwd = std.process.currentPathAlloc(io, self.gpa) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return "",
        };
        return self.cwd orelse "";
    }

    /// Opens the folder `folder` as the project, starts listing its build's
    /// steps, and puts it first among the recent ones.
    pub fn open(self: *Projects, io: Io, folder: []const u8) OpenError!void {
        const full = Io.Dir.cwd().realPathFileAlloc(io, folder, self.gpa) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.FolderNotFound,
        };
        defer self.gpa.free(full);
        var d = Io.Dir.cwd().openDir(io, full, .{}) catch return error.FolderNotFound;
        d.close(io);
        var p = try self.read(io, full);
        errdefer p.deinit();
        try p.listSteps(io, self.process_options);
        if (self.current) |*old| old.deinit();
        self.current = p;
        self.named = true;
        try self.remember(full);
    }

    /// Puts `folder` first among the recent projects.
    fn remember(self: *Projects, folder: []const u8) Allocator.Error!void {
        const own = try self.gpa.dupe(u8, folder);
        errdefer self.gpa.free(own);
        for (self.recent.items, 0..) |r, i| if (project_mod.CompileCommands.samePath(r, folder)) {
            self.gpa.free(self.recent.orderedRemove(i));
            break;
        };
        try self.recent.insert(self.gpa, 0, own);
        if (self.recent.items.len > max_recent) self.gpa.free(self.recent.pop() orelse return);
    }

    /// `path` made absolute against the working folder, in `arena`, to
    /// compare one path with another; as it is if the folder is not known.
    pub fn absolute(self: *Projects, arena: Allocator, io: Io, path: []const u8) Allocator.Error![]const u8 {
        if (Io.Dir.path.isAbsolute(path)) return Io.Dir.path.resolveAlloc(arena, &.{path});
        const cwd = try self.workingFolder(io);
        if (cwd.len == 0) return path;
        return Io.Dir.path.resolveAlloc(arena, &.{ cwd, path });
    }

    /// Reads the folder again at the next use: files were written.
    pub fn markStale(self: *Projects) void {
        if (self.current) |*p| p.markStale();
    }

    /// How many times the project was marked stale.
    pub fn stales(self: *const Projects) u64 {
        return if (self.current) |*p| p.stales else 0;
    }

    /// Takes what the processes run for the project gave, and reads its
    /// compilation database again where it may have changed.
    pub fn poll(self: *Projects, io: ?Io) Allocator.Error!void {
        const p = &(self.current orelse return);
        _ = try p.poll();
        if (io) |i| try p.refreshCommands(i);
    }

    /// Reads the project's settings again if `path` is its settings file,
    /// which was written; whether it was.
    pub fn saved(self: *Projects, io: Io, path: []const u8) Allocator.Error!bool {
        const p = &(self.current orelse return false);
        var buf: [Io.Dir.max_path_bytes]u8 = undefined;
        var fba: std.heap.FixedBufferAllocator = .init(&buf);
        const settings = p.settingsPath(fba.allocator()) catch return false;
        if (!project_mod.CompileCommands.samePath(settings, path)) return false;
        try p.reloadSettings(io);
        return true;
    }

    /// Reads the recent projects of the user file's text.
    pub fn readRecent(self: *Projects, text: []const u8) Allocator.Error!void {
        var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const parsed = try metadesk.parseText(arena, "", text);
        var it = parsed.root.first;
        while (it) |n| : (it = n.next) {
            if (!std.mem.eql(u8, n.string, "recent_project")) continue;
            const folder = try settings_text.value(arena, n, "path") orelse continue;
            if (self.recent.items.len >= max_recent) break;
            try self.recent.append(self.gpa, try self.gpa.dupe(u8, folder));
        }
    }

    /// The recent projects as config text for the user file.
    pub fn writeRecent(self: *const Projects, gpa: Allocator) Allocator.Error![]u8 {
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        var parts: std.ArrayList([]const u8) = .empty;
        for (self.recent.items) |r| {
            const n = try Node.new(arena, null, "recent_project");
            const p = try Node.new(arena, n, "path");
            _ = try Node.new(arena, p, r);
            const name = try Node.new(arena, n, "name");
            _ = try Node.new(arena, name, Io.Dir.path.basename(r));
            try parts.append(arena, try metadesk.text(arena, n));
        }
        return std.mem.concat(gpa, u8, parts.items);
    }
};
