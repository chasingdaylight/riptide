//! A project: the folder RIPTIDE opened, and what it knows of it from the
//! project's own files (design, "Projects"): the folder's tree, the steps
//! of its `build.zig` as its build lists them, the flags of its C files
//! from `compile_commands.json`, its forms by their files' names, and
//! RIPTIDE's settings for it (`Settings.file_name`). Plain data; the build's
//! steps are listed by a child process on a thread of its own.

const std = @import("std");
const files_mod = @import("files.zig");
const steps_mod = @import("steps.zig");
const CompileCommands = @import("CompileCommands.zig");
const Build = @import("Build.zig");
const Process = @import("Process.zig");
const Saver = @import("../saving/Saver.zig");
const Settings = @import("Settings.zig");
const debugging = @import("debugging.zig");
const Tree = @import("Tree.zig");
const TestRun = @import("TestRun.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const path = Io.Dir.path;

const Project = @This();

/// Where listing the build's steps is.
pub const Steps = union(enum) {
    /// The folder has no `build.zig`, or none was asked for.
    none,
    listing,
    listed: []const steps_mod.Step,
    /// The build said why it could not list them, or the Zig could not be
    /// started.
    failed: []const u8,
};

gpa: Allocator,
/// The folder, as given; "" or "." for the working folder.
root: []const u8,
/// The folder's name.
name: []const u8,
settings: Settings,
saver: Saver = .{},
tree: Tree,
compile_commands: ?CompileCommands = null,
steps: Steps = .none,
steps_arena: std.heap.ArenaAllocator,
listing: ?*Process = null,
listing_output: std.ArrayList(u8) = .empty,
/// The last run of the build, or the one going on.
build: Build,
/// Every file, listed when first asked for.
files_arena: std.heap.ArenaAllocator,
all_files: ?[]const []const u8 = null,
/// Counts `markStale`, for what reads the folder in its own way (the Git view).
stales: u64 = 0,
/// `stales` when the compilation database was last read.
commands_read_at: u64 = 0,

/// The project of the folder `root`, which it copies: its settings and
/// compilation database read; the tree is read as it is shown, and the
/// steps by `listSteps`.
pub fn open(gpa: Allocator, io: Io, root: []const u8) Allocator.Error!Project {
    const own_root = try gpa.dupe(u8, root);
    errdefer gpa.free(own_root);
    var tree: Tree = try .init(gpa, root);
    errdefer tree.deinit();
    var settings = try readSettings(gpa, io, root);
    errdefer settings.deinit();
    const db = CompileCommands.load(gpa, io, root) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.NotADatabase => null,
    };
    return .{
        .gpa = gpa,
        .root = own_root,
        .name = nameOf(own_root),
        .settings = settings,
        .tree = tree,
        .compile_commands = db,
        .steps_arena = .init(gpa),
        .files_arena = .init(gpa),
        .build = .init(gpa),
    };
}

pub fn deinit(self: *Project) void {
    self.build.deinit();
    if (self.listing) |p| p.finish();
    self.listing_output.deinit(self.gpa);
    self.files_arena.deinit();
    self.steps_arena.deinit();
    if (self.compile_commands) |*c| c.deinit();
    self.tree.deinit();
    self.settings.deinit();
    self.gpa.free(self.root);
}

/// The folder's own name; `.` for the working folder.
fn nameOf(root: []const u8) []const u8 {
    const trimmed = std.mem.trimEnd(u8, root, "/\\");
    const base = path.basename(trimmed);
    return if (base.len == 0) "." else base;
}

/// The path of `name` in the folder, in `arena`.
pub fn pathOf(self: *const Project, arena: Allocator, name: []const u8) Allocator.Error![]const u8 {
    return Tree.join(arena, self.root, name);
}

/// The path of the settings file, in `arena`.
pub fn settingsPath(self: *const Project, arena: Allocator) Allocator.Error![]const u8 {
    return Tree.join(arena, self.root, Settings.file_name);
}

/// The settings of the folder's settings file, the defaults without one.
fn readSettings(gpa: Allocator, io: Io, root: []const u8) Allocator.Error!Settings {
    var scratch: std.heap.ArenaAllocator = .init(gpa);
    defer scratch.deinit();
    const p = try Tree.join(scratch.allocator(), root, Settings.file_name);
    const text = Io.Dir.cwd().readFileAlloc(io, p, scratch.allocator(), .limited(1 << 20)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return .init(gpa),
    };
    return Settings.read(gpa, text);
}

pub const SaveError = Allocator.Error || error{CannotWrite};

/// Writes the settings to the settings file. Where that failed part way, the
/// next start finishes it from its copy (`Saver.finish`).
pub fn saveSettings(self: *const Project, io: Io) SaveError!void {
    var scratch: std.heap.ArenaAllocator = .init(self.gpa);
    defer scratch.deinit();
    const a = scratch.allocator();
    const text = try self.settings.write(a);
    self.saver.save(self.gpa, io, try self.settingsPath(a), text) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => error.CannotWrite,
    };
}

/// Puts a breakpoint on line `line` of `file`, or takes out the one there,
/// and writes the settings; whether one was put. The file is kept relative
/// to the folder when it is in it.
pub fn toggleBreakpoint(self: *Project, io: Io, file: []const u8, line: u32, column: u32) SaveError!bool {
    var scratch: std.heap.ArenaAllocator = .init(self.gpa);
    defer scratch.deinit();
    const a = scratch.allocator();
    const kept = try debugging.relative(a, self.root, file);
    const put = try self.settings.debugging.toggleLine(a, self.root, kept, line, column);
    try self.saveSettings(io);
    return put;
}

/// Puts a breakpoint at the address expression `expr`, or takes out the
/// one there, and writes the settings; whether one was put.
pub fn toggleAddressBreakpoint(self: *Project, io: Io, expr: []const u8) SaveError!bool {
    const put = try self.settings.debugging.toggleAddress(expr);
    try self.saveSettings(io);
    return put;
}

/// Puts a breakpoint on the writes of `size` bytes at `address` and writes
/// the settings.
pub fn addWriteBreakpoint(self: *Project, io: Io, address: []const u8, size: u32, label: []const u8) SaveError!void {
    try self.settings.debugging.addWriteBreakpoint(address, size, label);
    try self.saveSettings(io);
}

/// Puts a breakpoint on the loads of the modules `pattern` names, unless one
/// is there, and writes the settings; whether it did.
pub fn addModuleBreakpoint(self: *Project, io: Io, pattern: []const u8) SaveError!bool {
    if (!try self.settings.debugging.addModuleBreakpoint(pattern)) return false;
    try self.saveSettings(io);
    return true;
}

/// Takes every breakpoint out and writes the settings.
pub fn clearBreakpoints(self: *Project, io: Io) SaveError!void {
    self.settings.debugging.breakpoints.clearRetainingCapacity();
    try self.saveSettings(io);
}

/// Gives watch `i` the expression `text`, or puts a new one where `i` is
/// past the others, and writes the settings.
pub fn setWatch(self: *Project, io: Io, i: usize, text: []const u8) SaveError!void {
    try self.settings.debugging.setWatch(i, text);
    try self.saveSettings(io);
}

/// Takes watch `i` out and writes the settings.
pub fn removeWatch(self: *Project, io: Io, i: usize) SaveError!void {
    self.settings.debugging.removeWatch(i);
    try self.saveSettings(io);
}

/// Enables or disables breakpoint or target `i` and writes the settings.
pub fn setEntryEnabled(self: *Project, io: Io, entry: debugging.Entry, i: usize, on: bool) SaveError!void {
    self.settings.debugging.setEnabled(entry, i, on);
    try self.saveSettings(io);
}

/// Entry `i`'s field `name` given `text`, and the settings
/// written where it has that field.
pub fn setEntryField(self: *Project, io: Io, entry: debugging.Entry, i: usize, name: []const u8, text: []const u8) SaveError!void {
    if (try self.settings.debugging.setField(entry, i, name, text)) try self.saveSettings(io);
}

/// `add_target` of the program `exe`, an absolute path: run in its folder
/// (the project's when it is there), the only target enabled, its paths
/// in the project's folder kept relative to it; the settings written.
pub fn addTarget(self: *Project, io: Io, exe: []const u8) SaveError!void {
    var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const dir = Io.Dir.path.dirname(exe) orelse "";
    const here = dir.len == 0 or std.mem.eql(u8, try debugging.normalized(a, "", dir), try debugging.normalized(a, "", self.root));
    const wd = if (here) "" else try a.print("{s}/", .{try debugging.relative(a, self.root, dir)});
    try self.settings.debugging.addTarget(try debugging.relative(a, self.root, exe), wd);
    try self.saveSettings(io);
}

/// Takes entry `i` out and writes the settings.
pub fn removeEntry(self: *Project, io: Io, entry: debugging.Entry, i: usize) SaveError!void {
    self.settings.debugging.remove(entry, i);
    try self.saveSettings(io);
}

/// Reads the settings file again, after it was written.
pub fn reloadSettings(self: *Project, io: Io) Allocator.Error!void {
    const fresh = try readSettings(self.gpa, io, self.root);
    self.settings.deinit();
    self.settings = fresh;
}

/// The Zig that builds the project: the settings', or `zig` on `PATH`.
pub fn zig(self: *const Project) []const u8 {
    return if (self.settings.zig.len == 0) "zig" else self.settings.zig;
}

/// Whether the folder has a `build.zig`.
pub fn hasBuild(self: *const Project, io: Io) bool {
    var buf: [Io.Dir.max_path_bytes]u8 = undefined;
    var fba: std.heap.FixedBufferAllocator = .init(&buf);
    const p = Tree.join(fba.allocator(), self.root, "build.zig") catch return false;
    Io.Dir.cwd().access(io, p, .{}) catch return false;
    return true;
}

/// Starts listing the build's steps with `zig build -l`, if the folder has
/// a `build.zig`; `poll` takes the list when the build has given it.
pub fn listSteps(self: *Project, io: Io, options: Process.Options) (Allocator.Error || std.Thread.SpawnError)!void {
    if (self.listing) |p| p.finish();
    self.listing = null;
    self.listing_output.clearRetainingCapacity();
    _ = self.steps_arena.reset(.retain_capacity);
    if (!self.hasBuild(io)) {
        self.steps = .none;
        return;
    }
    var o = options;
    o.cwd = self.root;
    const argv = steps_mod.listArgs(self.zig());
    self.listing = try Process.start(self.gpa, io, &argv, o);
    self.steps = .listing;
}

/// Takes what the listing of the steps gave; true when it ended now.
pub fn poll(self: *Project) Allocator.Error!bool {
    const p = self.listing orelse return false;
    const end = try p.take(self.gpa, &self.listing_output) orelse return false;
    const a = self.steps_arena.allocator();
    const out = self.listing_output.items;
    self.steps = switch (end) {
        .exited => |code| if (code == 0) .{ .listed = try steps_mod.parse(a, out) } else .{ .failed = try a.dupe(u8, out) },
        .killed, .stopped => .{ .failed = try a.dupe(u8, out) },
        .failed => |why| .{ .failed = try a.print("{s} could not be started ({s}); set \"zig\" in {s}.", .{ self.zig(), why, Settings.file_name }) },
    };
    p.finish();
    self.listing = null;
    self.listing_output.clearRetainingCapacity();
    return true;
}

/// The build's default step, if the steps are listed and one is.
pub fn defaultStep(self: *const Project) ?[]const u8 {
    const list = switch (self.steps) {
        .listed => |l| l,
        else => return null,
    };
    for (list) |s| if (s.default) return s.name;
    return null;
}

/// Starts the build's step that builds the project (`buildStep`), the one
/// that runs its program (`runStep`) or the one that runs its tests (`testStep`).
pub fn startBuild(self: *Project, io: Io, kind: Build.Kind, options: Process.Options) (Allocator.Error || std.Thread.SpawnError)!void {
    const step = switch (kind) {
        .build => self.settings.buildStep(),
        .run => self.settings.runStep(),
        .@"test", .list_tests => self.settings.testStep(),
    };
    try self.build.start(io, kind, self.zig(), step, self.settings.current(), self.root, options, null);
}

/// Runs the tests `only` names of the test step, the others keeping their
/// results from the last run (#341).
pub fn startTests(self: *Project, io: Io, only: []const TestRun.Pick, options: Process.Options) (Allocator.Error || std.Thread.SpawnError)!void {
    try self.build.start(io, .@"test", self.zig(), self.settings.testStep(), self.settings.current(), self.root, options, only);
}

/// Every file of the folder (`files.list`), listed when first asked for.
pub fn files(self: *Project, io: Io) Allocator.Error![]const []const u8 {
    if (self.all_files) |f| return f;
    const f = try files_mod.list(self.files_arena.allocator(), io, self.root);
    self.all_files = f;
    return f;
}

/// The project's forms (`files.forms`), in `arena`.
pub fn forms(self: *Project, arena: Allocator, io: Io) Allocator.Error![]const []const u8 {
    return files_mod.forms(arena, try self.files(io));
}

/// Reads the folder again, its tree and its files, at their next use:
/// files were written.
pub fn markStale(self: *Project) void {
    self.tree.stale = true;
    self.stales += 1;
    self.all_files = null;
    _ = self.files_arena.reset(.retain_capacity);
}

/// Reads the compilation database again where files were written since it
/// was read: a build may have made it.
pub fn refreshCommands(self: *Project, io: Io) Allocator.Error!void {
    if (self.commands_read_at == self.stales) return;
    self.commands_read_at = self.stales;
    const db = CompileCommands.load(self.gpa, io, self.root) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        // written at this moment, perhaps: the one before stands
        error.NotADatabase => return,
    };
    if (self.compile_commands) |*old| old.deinit();
    self.compile_commands = db;
}

/// The flags of the C file `file` from the compilation database, in
/// `arena`; null when it has no entry.
pub fn flagsOf(self: *const Project, arena: Allocator, file: []const u8) Allocator.Error!?CompileCommands.Flags {
    const db = &(self.compile_commands orelse return null);
    const e = try db.find(arena, file) orelse return null;
    return try CompileCommands.flags(arena, e);
}
