//! The compilation database clangd and clang-tidy are given for a project
//! whose commands are `zig cc`'s (#470). clangd cannot ask `zig` for its
//! headers, so RIPTIDE does, once for each target the commands name, and
//! writes the database again with Clang's commands in its own local folder,
//! one folder per project; the project's own stays as it is. Written again
//! when the project's changes, which clangd notices.

const std = @import("std");
const project_mod = @import("../project/__root__.zig");
const server_setup = @import("server_setup.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const CompileCommands = project_mod.CompileCommands;
const Process = project_mod.Process;
const zig_cc = project_mod.zig_cc;

/// Zig's answer to a question, by the program and its arguments.
const Known = struct {
    question: []const u8,
    /// Null where Zig had none.
    answer: ?zig_cc.Answer,
    /// The place of Clang's own headers in the answer.
    clangs: usize,
};

pub const Database = struct {
    gpa: Allocator,
    /// Holds what follows; reset with it.
    arena: std.heap.ArenaAllocator,
    root: []const u8 = "",
    /// The project's `zig` setting, which a bare `zig` stands for.
    zig: []const u8 = "",
    db: ?CompileCommands = null,
    /// The project's count of changes the database was read at.
    read_at: ?u64 = null,
    known: std.ArrayList(Known) = .empty,
    process: ?*Process = null,
    /// What the process answers.
    asked: []const u8 = "",
    output: std.ArrayList(u8) = .empty,
    /// The folder written to; empty until it is.
    dir: []const u8 = "",
    /// Whether `db` is written.
    written: bool = false,
    /// Counts the times its file changed.
    writes: u64 = 0,

    pub fn init(gpa: Allocator) Database {
        return .{ .gpa = gpa, .arena = .init(gpa) };
    }

    pub fn deinit(self: *Database) void {
        if (self.process) |p| p.finish();
        if (self.db) |*d| d.deinit();
        self.output.deinit(self.gpa);
        self.arena.deinit();
    }

    pub fn reset(self: *Database) void {
        const gpa = self.gpa;
        self.deinit();
        self.* = .init(gpa);
    }
};

/// The folder of the database for clangd and clang-tidy: the project's, `root`, unless its
/// commands are `zig cc`'s; null while Zig is asked.
pub fn poll(fr: *Frame, arena: Allocator, io: Io, p: *const project_mod.Project, root: []const u8) Allocator.Error!?[]const u8 {
    const self = &fr.servers.database;
    const local = fr.packages.local orelse return root;
    if (!std.mem.eql(u8, self.root, root) or !std.mem.eql(u8, self.zig, p.settings.zig)) {
        self.reset();
        self.root = try self.arena.allocator().dupe(u8, root);
        self.zig = try self.arena.allocator().dupe(u8, p.settings.zig);
    }
    try take(fr, self, io);
    if (self.process == null) try read(fr, self, io);
    const db = if (self.db) |*d| d else return root;
    if (!self.written and self.process == null) {
        for (db.entries) |e| {
            if (!zig_cc.isZigCc(e.args)) continue;
            const argv = try questionOf(arena, self, e);
            if (find(self, try CompileCommands.join(arena, argv)) != null) continue;
            try ask(fr, self, io, argv);
            break;
        } else {
            self.written = true;
            try write(fr, self, arena, io, local, db.entries);
        }
    }
    if (self.dir.len != 0) return self.dir;
    return if (self.written) root else null;
}

/// Reads the project's database again where the project changed; none is
/// kept where no command is `zig cc`'s.
fn read(fr: *Frame, self: *Database, io: Io) Allocator.Error!void {
    const now = fr.projects.stales();
    if (self.read_at == now) return;
    self.read_at = now;
    var db = CompileCommands.load(self.gpa, io, self.root) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        // written at this moment, perhaps: the one before stands
        error.NotADatabase => return,
    } orelse return;
    const any = for (db.entries) |e| {
        if (zig_cc.isZigCc(e.args)) break true;
    } else false;
    if (self.db) |*old| old.deinit();
    self.db = null;
    if (any) self.db = db else db.deinit();
    self.written = false;
}

fn questionOf(arena: Allocator, self: *const Database, e: CompileCommands.Entry) Allocator.Error![]const []const u8 {
    const program = e.args[0];
    const bare = std.mem.findAny(u8, program, "/\\") == null;
    const exe = if (bare and self.zig.len != 0) try server_setup.programPath(arena, self.zig, self.root) else if (bare) program else try Io.Dir.path.resolveAlloc(arena, &.{ self.root, e.directory, program });
    return std.mem.concat(arena, []const u8, &.{ &.{exe}, try zig_cc.question(arena, e.args) });
}

fn find(self: *const Database, question: []const u8) ?Known {
    for (self.known.items) |k| if (std.mem.eql(u8, k.question, question)) return k;
    return null;
}

fn ask(fr: *Frame, self: *Database, io: Io, argv: []const []const u8) Allocator.Error!void {
    var options = fr.projects.process_options;
    options.cwd = self.root;
    self.asked = try CompileCommands.join(self.arena.allocator(), argv);
    self.output.clearRetainingCapacity();
    self.process = Process.start(self.gpa, io, argv, options) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return keep(fr, self, null, 0),
    };
}

fn take(fr: *Frame, self: *Database, io: Io) Allocator.Error!void {
    const process = self.process orelse return;
    _ = try process.take(self.gpa, &self.output) orelse return;
    process.finish();
    self.process = null;
    const a = self.arena.allocator();
    const got = try zig_cc.answer(a, try a.dupe(u8, self.output.items));
    try keep(fr, self, got, if (got) |g| try clangsOwn(a, io, g.dirs) else 0);
}

fn keep(fr: *Frame, self: *Database, got: ?zig_cc.Answer, clangs: usize) Allocator.Error!void {
    if (got == null) fr.setStatus("zig cc did not say where its headers are; clangd may not find them");
    try self.known.append(self.arena.allocator(), .{ .question = self.asked, .answer = got, .clangs = clangs });
}

/// The place in `dirs` of the headers that come with Clang; its length for
/// none.
fn clangsOwn(arena: Allocator, io: Io, dirs: []const []const u8) Allocator.Error!usize {
    for (dirs, 0..) |d, i| {
        const file = try Io.Dir.path.join(arena, &.{ d, "__stddef_size_t.h" });
        if (Io.Dir.cwd().access(io, file, .{})) |_| return i else |_| {}
    }
    return dirs.len;
}

/// Writes `entries` for clangd under `local`, `zig cc`'s as Clang's where
/// Zig answered; the project's own database serves where it cannot.
fn write(fr: *Frame, self: *Database, arena: Allocator, io: Io, local: []const u8, entries: []const CompileCommands.Entry) Allocator.Error!void {
    const out = try arena.dupe(CompileCommands.Entry, entries);
    for (out) |*e| {
        e.directory = try Io.Dir.path.resolveAlloc(arena, &.{ self.root, e.directory });
        e.file = try Io.Dir.path.resolveAlloc(arena, &.{ self.root, e.file });
        if (!zig_cc.isZigCc(e.args)) continue;
        const k = find(self, try CompileCommands.join(arena, try questionOf(arena, self, e.*))) orelse continue;
        if (k.answer) |a| e.args = try zig_cc.asClang(arena, e.args, a, k.clangs);
    }
    const text = try zig_cc.write(arena, out);
    const hash = std.hash.Wyhash.hash(0, try std.ascii.allocLowerString(arena, self.root));
    const path = try arena.print("{s}{c}clangd{c}{x:0>16}", .{ local, Io.Dir.path.sep, Io.Dir.path.sep, hash });
    var dir = Io.Dir.cwd().createDirPathOpen(io, path, .{}) catch return failed(fr);
    defer dir.close(io);
    const old = dir.readFileAlloc(io, CompileCommands.file_name, arena, .limited(1 << 28)) catch "";
    if (!std.mem.eql(u8, old, text)) {
        dir.writeFile(io, .{ .sub_path = CompileCommands.file_name, .data = text }) catch return failed(fr);
        self.writes += 1;
    }
    if (self.dir.len == 0) self.dir = try self.arena.allocator().dupe(u8, path);
}

fn failed(fr: *Frame) void {
    fr.setStatus("The compile commands for clangd could not be written to RIPTIDE's local folder");
}
