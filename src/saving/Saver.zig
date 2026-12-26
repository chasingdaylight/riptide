//! How RIPTIDE writes a file of the user's (#894; `docs/design.md`, "Saving
//! a file"): over the file itself, so that it stays the one it was with its
//! links, permissions, streams and times, and only once the whole new text
//! is on the disk in a copy, so that nothing that ends the program or fills
//! the disk leaves a cut file alone. The copy goes when the file is written;
//! one that is still there tells the next start what to finish.

const std = @import("std");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Saver = @This();

/// Of a copy: the text, then a line with its length, its hash and its file.
pub const ending = ".riptide_saving";
const tag = "riptide copy 1 ";
/// The copies one file may have, of saves that failed one after another.
const most = 9;

/// Where the copies go, the user's alone; without it, and where it cannot
/// be written, they go beside the file.
folder: ?[]const u8 = null,

pub const Error = Allocator.Error || error{
    /// No copy could be made: the file is as it was.
    NoCopy,
    /// The file is as it was.
    CannotWrite,
    /// The file is cut short or mixed; the copy has the new text.
    CutShort,
    /// The file is written, but not known to be on the disk; the copy is.
    NotOnDisk,
};

/// `err` for the status bar, after "Not saved: ".
pub fn why(err: Error) []const u8 {
    return switch (err) {
        error.OutOfMemory => "out of memory",
        error.NoCopy => "there is no room for the copy that is made first; the file is as it was",
        error.CannotWrite => "the file could not be written",
        error.CutShort => "the write failed part way and the file is damaged; keep this text open and save it again, or elsewhere",
        error.NotOnDisk => "the disk did not confirm the write; save it again, or elsewhere",
    };
}

/// Makes `bytes` the text of the file `path`, which is made if it is not
/// there.
pub fn save(self: Saver, gpa: Allocator, io: Io, path: []const u8, bytes: []const u8) Error!void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const whole = try absolute(arena, io, path);
    var made = false;
    const f = Io.Dir.cwd().openFile(io, whole, .{ .mode = .read_write, .allow_directory = false }) catch |err| switch (err) {
        error.FileNotFound => new: {
            made = true;
            break :new Io.Dir.cwd().createFile(io, whole, .{ .exclusive = true, .read = true }) catch return error.CannotWrite;
        },
        else => return error.CannotWrite,
    };
    var open = true;
    defer if (open) f.close(io);
    const wrote = self.saveTo(arena, io, f, whole, bytes);
    // one made for nothing goes, unless its copy stays for it
    if (made) if (wrote) |_| {} else |err| switch (err) {
        error.CutShort, error.NotOnDisk => {},
        error.OutOfMemory, error.NoCopy, error.CannotWrite => {
            f.close(io);
            open = false;
            Io.Dir.cwd().deleteFile(io, whole) catch {};
        },
    };
    return wrote;
}

fn saveTo(self: Saver, arena: Allocator, io: Io, f: Io.File, path: []const u8, bytes: []const u8) Error!void {
    const st = f.stat(io) catch return error.CannotWrite;
    const old = try arena.alloc(u8, std.math.cast(usize, st.size) orelse return error.CannotWrite);
    const n = f.readPositionalAll(io, old, 0) catch return error.CannotWrite;
    if (n != old.len) return error.CannotWrite;
    const copy = try self.makeCopy(arena, io, path, bytes) orelse return error.NoCopy;
    var keep = false;
    defer {
        copy.file.close(io);
        if (!keep) Io.Dir.cwd().deleteFile(io, copy.path) catch {};
    }
    // it has what the copies of saves before were for
    try self.forgetBut(arena, io, path, copy.path);
    keep = true;
    overwrite(io, f, old.len, bytes) catch {
        putBack(io, f, old, st.mtime) catch return error.CutShort;
        keep = false;
        return error.CannotWrite;
    };
    f.sync(io) catch return error.NotOnDisk;
    keep = false;
}

/// Takes the room for a longer text before the old one is touched, so that
/// a full disk is found then.
fn overwrite(io: Io, f: Io.File, old_len: usize, bytes: []const u8) !void {
    if (bytes.len > old_len) try f.setLength(io, bytes.len);
    try f.writePositionalAll(io, bytes, 0);
    if (bytes.len < old_len) try f.setLength(io, bytes.len);
}

fn putBack(io: Io, f: Io.File, old: []const u8, mtime: Io.Timestamp) !void {
    try f.setLength(io, old.len);
    try f.writePositionalAll(io, old, 0);
    try f.sync(io);
    // unchanged to whoever looks
    f.setTimestamps(io, .{ .modify_timestamp = .init(mtime) }) catch {};
}

const Copy = struct {
    path: []const u8,
    /// Locked while it is needed, so that another RIPTIDE leaves it alone.
    file: Io.File,
};

/// The copy of `bytes`, whole and on the disk; null where there is no place
/// for one.
fn makeCopy(self: Saver, arena: Allocator, io: Io, path: []const u8, bytes: []const u8) Allocator.Error!?Copy {
    const last = try arena.print("\n{s}{d} {x:0>16} {s}\n", .{ tag, bytes.len, std.hash.Wyhash.hash(0, bytes), path });
    if (self.folder) |folder| Io.Dir.cwd().createDirPath(io, folder) catch {};
    for (try self.stems(arena, path)) |stem| for (1..most + 1) |n| {
        const p = try nameOf(arena, stem, n);
        const file = Io.Dir.cwd().createFile(io, p, .{ .exclusive = true, .lock = .exclusive, .lock_nonblocking = true }) catch |err| switch (err) {
            error.PathAlreadyExists => continue,
            else => break,
        };
        if (writeCopy(io, file, bytes, last)) |_| return .{ .path = p, .file = file } else |_| {}
        file.close(io);
        Io.Dir.cwd().deleteFile(io, p) catch {};
        break;
    };
    return null;
}

fn writeCopy(io: Io, file: Io.File, bytes: []const u8, last: []const u8) !void {
    try file.writePositionalAll(io, bytes, 0);
    try file.writePositionalAll(io, last, bytes.len);
    try file.sync(io);
}

/// What the names of `path`'s copies begin with, in each place.
fn stems(self: Saver, arena: Allocator, path: []const u8) Allocator.Error![]const []const u8 {
    const folder = self.folder orelse return arena.dupe([]const u8, &.{path});
    var h: std.hash.Wyhash = .init(0);
    for (path) |c| h.update(&.{if (c == '\\') '/' else std.ascii.toLower(c)});
    const base = Io.Dir.path.basename(path);
    // the name is for people; the hash tells files apart
    const name = if (base.len <= 100 and std.mem.findAny(u8, base, "\\/:") == null) base else "file";
    const own = try arena.print("{s}{s}{s}-{x:0>16}", .{ folder, Io.Dir.path.sep_str, name, h.final() });
    return arena.dupe([]const u8, &.{ own, path });
}

fn nameOf(arena: Allocator, stem: []const u8, n: usize) Allocator.Error![]const u8 {
    return if (n == 1) std.mem.concat(arena, u8, &.{ stem, ending }) else arena.print("{s}.{d}{s}", .{ stem, n, ending });
}

/// A copy found: its save did not end.
pub const Found = struct {
    copy: []const u8,
    /// The file it is for.
    path: []const u8,
    bytes: []const u8,
    mtime: Io.Timestamp,
};

/// The whole copies in the folder, in `arena`. One cut short goes: its file
/// was not begun.
pub fn found(self: Saver, arena: Allocator, io: Io) Allocator.Error![]const Found {
    var out: std.ArrayList(Found) = .empty;
    const folder = self.folder orelse return out.items;
    var names: std.ArrayList([]const u8) = .empty;
    var dir = Io.Dir.cwd().openDir(io, folder, .{ .iterate = true }) catch return out.items;
    defer dir.close(io);
    var it = dir.iterate();
    while (it.next(io) catch null) |e| {
        if (std.mem.endsWith(u8, e.name, ending)) try names.append(arena, try Io.Dir.path.join(arena, &.{ folder, e.name }));
    }
    for (names.items) |p| if (try read(arena, io, p)) |c| try out.append(arena, c);
    return out.items;
}

/// The copy `p`; null where there is none, another RIPTIDE is writing it,
/// or it cannot be read. One that is not whole is deleted.
fn read(arena: Allocator, io: Io, p: []const u8) Allocator.Error!?Found {
    const cut = cut: {
        const f = Io.Dir.cwd().openFile(io, p, .{ .lock = .exclusive, .lock_nonblocking = true, .allow_directory = false }) catch return null;
        defer f.close(io);
        const st = f.stat(io) catch return null;
        const all = try arena.alloc(u8, std.math.cast(usize, st.size) orelse return null);
        const n = f.readPositionalAll(io, all, 0) catch return null;
        if (parse(all[0..n])) |c| return .{ .copy = p, .path = c.path, .bytes = c.bytes, .mtime = st.mtime };
        break :cut true;
    };
    if (cut) Io.Dir.cwd().deleteFile(io, p) catch {};
    return null;
}

fn parse(all: []const u8) ?struct { path: []const u8, bytes: []const u8 } {
    if (!std.mem.endsWith(u8, all, "\n")) return null;
    const start = (std.mem.findScalarLast(u8, all[0 .. all.len - 1], '\n') orelse return null) + 1;
    const line = all[start .. all.len - 1];
    if (!std.mem.startsWith(u8, line, tag)) return null;
    var words = std.mem.splitScalar(u8, line[tag.len..], ' ');
    const len = std.fmt.parseInt(usize, words.next() orelse return null, 10) catch return null;
    const hash = std.fmt.parseInt(u64, words.next() orelse return null, 16) catch return null;
    if (len != start - 1 or std.hash.Wyhash.hash(0, all[0..len]) != hash) return null;
    return .{ .path = words.rest(), .bytes = all[0..len] };
}

/// The latest whole copy beside the file `path`, in `arena`; the folder is not
/// looked in. It is `path`'s by its name, as the file may have been moved.
pub fn beside(arena: Allocator, io: Io, path: []const u8) Allocator.Error!?Found {
    const whole = try absolute(arena, io, path);
    var c = try latest(arena, io, &.{whole}) orelse return null;
    c.path = whole;
    return c;
}

fn latest(arena: Allocator, io: Io, names: []const []const u8) Allocator.Error!?Found {
    var last: ?Found = null;
    for (names) |stem| for (1..most + 1) |n| {
        const c = try read(arena, io, try nameOf(arena, stem, n)) orelse continue;
        if (last) |l| if (l.mtime.nanoseconds >= c.mtime.nanoseconds) continue;
        last = c;
    };
    return last;
}

/// How much later than its copy a file is written by its save alone.
const same_save_ns = 10 * std.time.ns_per_s;

/// Ends a save of `path`, a file of settings, that did not end, before the
/// file is read; one that something else wrote since is left as it is.
pub fn finish(self: Saver, gpa: Allocator, io: Io, path: []const u8) Allocator.Error!void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const whole = try absolute(arena, io, path);
    const c = try latest(arena, io, try self.stems(arena, whole)) orelse return;
    if (!try holds(arena, io, whole, c.bytes)) {
        const since = if (Io.Dir.cwd().statFile(io, whole, .{})) |st| st.mtime.nanoseconds - c.mtime.nanoseconds else |_| 0;
        if (since < same_save_ns) self.save(gpa, io, whole, c.bytes) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            // the copy waits for the next start
            else => return,
        };
    }
    try self.forgetBut(arena, io, whole, "");
}

/// Whether the file `path` has the text `bytes`.
pub fn holds(gpa: Allocator, io: Io, path: []const u8, bytes: []const u8) Allocator.Error!bool {
    const st = Io.Dir.cwd().statFile(io, path, .{}) catch return false;
    if (st.size != bytes.len) return false;
    const now = Io.Dir.cwd().readFileAlloc(io, path, gpa, .unlimited) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return false,
    };
    defer gpa.free(now);
    return std.mem.eql(u8, now, bytes);
}

/// Deletes the copies kept for `path`, whose text is no longer wanted.
pub fn forget(self: Saver, gpa: Allocator, io: Io, path: []const u8) Allocator.Error!void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    return self.forgetBut(arena, io, try absolute(arena, io, path), "");
}

fn forgetBut(self: Saver, arena: Allocator, io: Io, path: []const u8, but: []const u8) Allocator.Error!void {
    for (try self.stems(arena, path)) |stem| for (1..most + 1) |n| {
        const p = try nameOf(arena, stem, n);
        if (std.mem.eql(u8, p, but)) continue;
        // one another RIPTIDE is writing stays
        const f = Io.Dir.cwd().openFile(io, p, .{ .lock = .exclusive, .lock_nonblocking = true, .allow_directory = false }) catch continue;
        f.close(io);
        Io.Dir.cwd().deleteFile(io, p) catch {};
    };
}

fn absolute(arena: Allocator, io: Io, path: []const u8) Allocator.Error![]const u8 {
    if (Io.Dir.path.isAbsolute(path)) return path;
    const cwd = std.process.currentPathAlloc(io, arena) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return path,
    };
    return Io.Dir.path.resolveAlloc(arena, &.{ cwd, path });
}
