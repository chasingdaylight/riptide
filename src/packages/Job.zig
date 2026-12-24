//! One package operation on a thread of its own, so that the window draws
//! on: the index fetched again, a package installed from its manifest
//! (downloaded, checked by its hash and size, unpacked), or one removed.
//! The window starts it and takes its outcome without waiting; what fetches
//! a file is given, since it is the platform's (WinHTTP, in `src/gui`), and
//! the tests give one that reads files of their own.

const std = @import("std");
const Cache = @import("Cache.zig");
const Manifest = @import("Manifest.zig");
const Store = @import("Store.zig");
const platform = @import("platform.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;

const Job = @This();

/// The most the index's archive may hold.
const max_archive_bytes = 64 * 1024 * 1024;

pub const FetchError = error{ Failed, TooLarge, Canceled, WriteFailed, OutOfMemory };

/// Writes the body of a URL to `out`, at most `limit` bytes, keeping the
/// job's `received` and `expected` and stopping when its `cancel` is set.
pub const Fetcher = struct {
    ctx: ?*anyopaque = null,
    get: *const fn (ctx: ?*anyopaque, gpa: Allocator, url: []const u8, out: *Io.Writer, limit: u64, job: *Job) FetchError!void,
};

/// Calls from the job's thread when it ends, for the window to wake.
pub const Wake = struct {
    ctx: ?*anyopaque = null,
    func: *const fn (ctx: ?*anyopaque) void,
};

pub const Places = struct {
    /// RIPTIDE's local folder (`%LOCALAPPDATA%\riptide`), absolute: the
    /// index, the packages and the downloads go in it.
    local: []const u8,
    /// The index repository's address (`package_index`).
    address: []const u8 = Cache.default_address,
};

pub const Op = union(enum) {
    refresh,
    /// The manifest's text.
    install: []const u8,
    /// The package's name.
    remove: []const u8,
};

pub const Outcome = union(enum) {
    done: []const u8,
    failed: []const u8,
};

gpa: Allocator,
io: Io,
arena: std.heap.ArenaAllocator,
places: Places,
op: Op,
fetcher: Fetcher,
wake: ?Wake,
thread: std.Thread = undefined,
/// Set to stop a download.
cancel: std.atomic.Value(bool) = .init(false),
/// The bytes downloaded so far, and how many are expected (0 when not
/// known).
received: std.atomic.Value(u64) = .init(0),
expected: std.atomic.Value(u64) = .init(0),
/// Set by the job's thread once, last.
outcome: ?Outcome = null,
ended: std.atomic.Value(bool) = .init(false),
joined: bool = false,

/// Starts `op` on a thread of its own; the job copies what it is given.
pub fn start(gpa: Allocator, io: Io, places: Places, fetcher: Fetcher, op: Op, wake: ?Wake) (Allocator.Error || std.Thread.SpawnError)!*Job {
    const self = try gpa.create(Job);
    errdefer gpa.destroy(self);
    self.* = .{ .gpa = gpa, .io = io, .arena = .init(gpa), .places = undefined, .op = undefined, .fetcher = fetcher, .wake = wake };
    errdefer self.arena.deinit();
    const a = self.arena.allocator();
    self.places = .{ .local = try a.dupe(u8, places.local), .address = try a.dupe(u8, places.address) };
    self.op = switch (op) {
        .refresh => .refresh,
        .install => |t| .{ .install = try a.dupe(u8, t) },
        .remove => |n| .{ .remove = try a.dupe(u8, n) },
    };
    self.thread = try std.Thread.spawn(.{}, run, .{self});
    return self;
}

/// How it ended; null while it runs.
pub fn poll(self: *Job) ?Outcome {
    if (!self.ended.load(.acquire)) return null;
    return self.outcome;
}

/// Waits for it to end, and how it did.
pub fn wait(self: *Job) Outcome {
    if (!self.joined) self.thread.join();
    self.joined = true;
    return self.outcome orelse .{ .failed = "The job ended without an outcome" };
}

/// Stops a download that runs, waits for the thread, and frees the job.
pub fn finish(self: *Job) void {
    self.cancel.store(true, .release);
    if (!self.joined) self.thread.join();
    self.arena.deinit();
    self.gpa.destroy(self);
}

fn run(self: *Job) void {
    const a = self.arena.allocator();
    self.outcome = self.work(a) catch |err| switch (err) {
        error.OutOfMemory => .{ .failed = "Out of memory" },
    };
    self.ended.store(true, .release);
    if (self.wake) |w| w.func(w.ctx);
}

fn work(self: *Job, a: Allocator) Allocator.Error!Outcome {
    return switch (self.op) {
        .refresh => self.refresh(a),
        .install => |text| self.install(a, text),
        .remove => |name| self.remove(a, name),
    };
}

fn failed(a: Allocator, comptime fmt: []const u8, args: anytype) Allocator.Error!Outcome {
    return .{ .failed = try a.print(fmt, args) };
}

fn refresh(self: *Job, a: Allocator) Allocator.Error!Outcome {
    var message: []const u8 = "";
    if (Cache.fetchWithGit(a, self.io, self.places.local, self.places.address, &message)) {
        return .{ .done = "The package index is up to date" };
    } else |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.GitFailed => return failed(a, "git could not fetch the package index: {s}", .{message}),
        error.CannotWrite => return failed(a, "The package index could not be written in {s}", .{self.places.local}),
        error.NoGit => {},
    }
    const url = try Cache.archiveUrl(a, self.places.address) orelse
        return failed(a, "git is not installed, and {s} has no archive to download instead", .{self.places.address});
    var local = Io.Dir.cwd().createDirPathOpen(self.io, self.places.local, .{}) catch
        return failed(a, "The package index could not be written in {s}", .{self.places.local});
    defer local.close(self.io);
    const zip = "downloads/index.zip";
    if (try self.download(a, local, url, max_archive_bytes, zip)) |why| return .{ .failed = why };
    defer local.deleteFile(self.io, zip) catch {};
    Cache.fromArchive(a, self.io, local, local, zip) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.NotAnIndex => return failed(a, "{s} is not an archive of a package index", .{url}),
        error.CannotWrite => return failed(a, "The package index could not be written in {s}", .{self.places.local}),
    };
    return .{ .done = "The package index is up to date (from its archive: git is not installed)" };
}

fn install(self: *Job, a: Allocator, text: []const u8) Allocator.Error!Outcome {
    const m = switch (try Manifest.read(a, text)) {
        .ok => |m| m,
        .bad => |p| return failed(a, "The manifest cannot be read: {s}", .{p.message}),
    };
    const d = m.download(platform.current) orelse return failed(a, "{s} {s} has no download for {s}", .{ m.title, m.version_text, platform.current });
    var local = Io.Dir.cwd().createDirPathOpen(self.io, self.places.local, .{}) catch
        return failed(a, "Packages cannot be written in {s}", .{self.places.local});
    defer local.close(self.io);
    var root = local.createDirPathOpen(self.io, "packages", .{ .open_options = .{ .iterate = true } }) catch
        return failed(a, "Packages cannot be written in {s}", .{self.places.local});
    defer root.close(self.io);
    const file = try a.print("downloads/{s}-{s}", .{ m.name, m.version_text });
    self.expected.store(d.size, .release);
    if (try self.download(a, local, d.url, d.size, file)) |why| return .{ .failed = why };
    defer local.deleteFile(self.io, file) catch {};
    Store.install(a, self.io, root, &m, text, platform.current, local, file) catch |err| return failed(a, "{s} {s} was not installed: {s}", .{ m.title, m.version_text, switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.WrongSize => "the download is not the size its manifest gives",
        error.WrongHash => "the download's SHA-256 is not its manifest's",
        error.CannotRead => "the download cannot be read",
        error.NoDownload => "it has no download for this machine",
        error.CannotUnpack => "the download is not a ZIP archive that can be unpacked",
        error.Missing => "what its manifest names is not in the download",
        error.CannotWrite => "its folder cannot be written",
        error.InUse => "a program of the version installed runs",
    } });
    return .{ .done = try a.print("{s} {s} installed", .{ m.title, m.version_text }) };
}

fn remove(self: *Job, a: Allocator, name: []const u8) Allocator.Error!Outcome {
    var root = Io.Dir.cwd().openDir(self.io, try Io.Dir.path.join(a, &.{ self.places.local, "packages" }), .{}) catch
        return failed(a, "{s} is not installed", .{name});
    defer root.close(self.io);
    root.access(self.io, name, .{}) catch return failed(a, "{s} is not installed", .{name});
    Store.remove(a, self.io, root, name) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InUse => return failed(a, "{s} could not be removed: a program of it runs", .{name}),
        else => return failed(a, "{s} could not be removed", .{name}),
    };
    return .{ .done = try a.print("{s} removed", .{name}) };
}

/// Downloads `url` to `sub_path` of `dir`, at most `limit` bytes; why not,
/// or null when it was.
fn download(self: *Job, a: Allocator, dir: Io.Dir, url: []const u8, limit: u64, sub_path: []const u8) Allocator.Error!?[]const u8 {
    if (Io.Dir.path.dirname(sub_path)) |d| dir.createDirPath(self.io, d) catch return try a.print("{s} cannot be written", .{d});
    var file = dir.createFile(self.io, sub_path, .{}) catch return try a.print("{s} cannot be written", .{sub_path});
    var ok = false;
    defer {
        file.close(self.io);
        if (!ok) dir.deleteFile(self.io, sub_path) catch {};
    }
    var buf: [64 * 1024]u8 = undefined;
    var w = file.writer(self.io, &buf);
    self.fetcher.get(self.fetcher.ctx, a, url, &w.interface, limit, self) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.Failed => try a.print("{s} could not be downloaded", .{url}),
        error.TooLarge => try a.print("{s} is larger than {d} bytes", .{ url, limit }),
        error.Canceled => "The download was stopped",
        error.WriteFailed => try a.print("{s} cannot be written", .{sub_path}),
    };
    w.interface.flush() catch return try a.print("{s} cannot be written", .{sub_path});
    ok = true;
    return null;
}
