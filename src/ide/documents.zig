//! The files open in `riptide ui`: a buffer for each path, shared by the
//! tabs that show it, read when first asked for and written back by save.
//! A large file asked for by `request` is read on a thread of its own, and
//! becomes a document at the first `poll` after its read ends; until then
//! `find` does not see it. Each document keeps its file's size and time as
//! read or saved, for `changedOnDisk` to tell when another program wrote it.

const std = @import("std");
const text = @import("rstd").text;
const editor = @import("../ui/__root__.zig").editor;
const syntax = @import("../syntax/__root__.zig");
const Load = @import("Load.zig");
const Saver = @import("../saving/Saver.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;

/// A file's buffer, by its path.
pub const Document = struct {
    path: []const u8,
    /// Which document made it was, counting from 1: a file opened again is
    /// another.
    id: u64,
    buf: text.Buffer,
    /// The syntax of a file in a language the editor knows.
    syntax: ?syntax.Syntax = null,
    /// The documents' queries.
    queries: *syntax.Queries,
    /// The folds of the text at the buffer's version `folds_version`.
    folds: []editor.Fold = &.{},
    /// The trees of its parts in other languages.
    layers: syntax.Layers,
    folds_version: ?u64 = null,
    /// The syntax tree they were read from (`Syntax.generation`).
    folds_tree: u64 = 0,
    /// The indentation the text's lines used when it was read; null when
    /// they told none.
    indent: ?text.whitespace.Indent = null,
    /// The text as it was read, and as it was last saved, for the editor to
    /// mark the lines changed since (#281).
    opened: text.Snapshot,
    saved: ?text.Snapshot = null,
    /// Counts the times it was saved.
    saves: u64 = 0,
    /// The file as it was read or saved; null where it was not looked at.
    stamp: ?Stamp = null,
    /// Whether its text is that of a save that did not end (`unfinished.zig`),
    /// whose copy is kept until this one is saved or given up.
    unfinished: bool = false,
    /// Whether a copy of such a save was looked for beside its file.
    looked: bool = false,
    /// What that gave, for the status bar (`unfinished.tell`).
    beside: enum { nothing, came_back, unreadable } = .nothing,
};

/// A file's size and time of its last write.
pub const Stamp = struct {
    size: u64,
    mtime: i96,

    /// The stamp of the file `path` now; null where it cannot be looked at.
    pub fn of(io: Io, path: []const u8) ?Stamp {
        const st = Io.Dir.cwd().statFile(io, path, .{}) catch return null;
        return .{ .size = st.size, .mtime = st.mtime.nanoseconds };
    }
};

/// What keeps a file from being read.
pub const OpenError = Allocator.Error || error{ FileNotFound, CannotRead, FileTooBig, InvalidUtf16 };
/// An `OpenError` that is kept: an error's number is another one in a
/// program compiled apart, and what is kept may be read by one.
pub const Unread = enum {
    out_of_memory,
    file_not_found,
    cannot_read,
    file_too_big,
    invalid_utf16,

    pub fn of(err: OpenError) Unread {
        return switch (err) {
            error.OutOfMemory => .out_of_memory,
            error.FileNotFound => .file_not_found,
            error.CannotRead => .cannot_read,
            error.FileTooBig => .file_too_big,
            error.InvalidUtf16 => .invalid_utf16,
        };
    }

    pub fn toError(self: Unread) OpenError {
        return switch (self) {
            .out_of_memory => error.OutOfMemory,
            .file_not_found => error.FileNotFound,
            .cannot_read => error.CannotRead,
            .file_too_big => error.FileTooBig,
            .invalid_utf16 => error.InvalidUtf16,
        };
    }
};
/// What keeps a file from being written.
pub const SaveError = Saver.Error || error{InvalidUtf8};

/// `err` for the status bar, after "Not saved: ".
pub fn notSaved(err: SaveError) []const u8 {
    return switch (err) {
        error.InvalidUtf8 => "the text is not valid UTF-8 for a UTF-16 file",
        else => |e| Saver.why(e),
    };
}

/// Files larger than this are not opened.
pub const max_bytes = 1 << 30;

/// The cursors of a file that is not open.
pub const Place = struct { selections: []const text.Selection, primary: usize };

/// A file whose read on a thread failed.
const Failure = struct { path: []u8, why: Unread };

pub const Documents = struct {
    gpa: Allocator,
    saver: Saver = .{},
    list: std.ArrayList(*Document) = .empty,
    /// Counts the documents made.
    made: u64 = 0,
    queries: syntax.Queries,
    /// The files being read on threads of their own.
    loads: std.ArrayList(*Load) = .empty,
    /// The reads on a thread that failed, kept so that they are not tried
    /// again at each frame; `forgetSaved` lets one be tried again.
    failed: std.ArrayList(Failure) = .empty,
    /// Files at least this large are read by `request` on a thread of
    /// their own.
    async_min_bytes: u64 = 1 << 20,
    /// Set when files may have been written by another program (the window
    /// activated), for `disk_changes.zig` to look at them.
    stale: bool = false,
    /// Whether the copy of a save that did not end is looked for beside each
    /// file opened; not while a session gives the texts it kept, which may
    /// be later (`unfinished.zig`).
    look_beside: bool = false,
    /// Where the cursors go in files not read yet, by path (#772).
    places: std.StringArrayHashMapUnmanaged(Place) = .empty,

    /// `gpa` must be one that two threads may use at once.
    pub fn init(gpa: Allocator) Documents {
        return .{ .gpa = gpa, .queries = .init(gpa) };
    }

    /// Waits for the reads still running.
    pub fn deinit(self: *Documents) void {
        for (self.loads.items) |l| {
            var done = l.finish();
            switch (done.result) {
                .buffer => |*b| b.deinit(),
                .unread => {},
            }
            self.gpa.free(done.path);
        }
        self.loads.deinit(self.gpa);
        for (self.failed.items) |f| self.gpa.free(f.path);
        self.failed.deinit(self.gpa);
        for (self.list.items) |d| self.destroy(d);
        self.list.deinit(self.gpa);
        self.queries.deinit();
        self.forgetPlaces();
        self.places.deinit(self.gpa);
    }

    fn destroy(self: *Documents, d: *Document) void {
        d.opened.deinit(self.gpa);
        if (d.saved) |*s| s.deinit(self.gpa);
        if (d.syntax) |*s| s.deinit();
        d.layers.deinit();
        self.gpa.free(d.folds);
        d.buf.deinit();
        self.gpa.free(d.path);
        self.gpa.destroy(d);
    }

    /// A number that changes with the texts and with which are open.
    pub fn textsKey(self: *const Documents) u64 {
        var h: std.hash.Wyhash = .init(0);
        for (self.list.items) |d| h.update(std.mem.asBytes(&[_]u64{ d.id, d.buf.version, d.saves }));
        return h.final();
    }

    /// The document of `path`, if it is open.
    pub fn find(self: *const Documents, path: []const u8) ?*Document {
        for (self.list.items) |d| if (std.mem.eql(u8, d.path, path)) return d;
        return null;
    }

    /// Whether `path` is being read on a thread of its own.
    pub fn isLoading(self: *const Documents, path: []const u8) bool {
        return self.loadIndex(path) != null;
    }

    fn loadIndex(self: *const Documents, path: []const u8) ?usize {
        for (self.loads.items, 0..) |l, i| if (std.mem.eql(u8, l.path, path)) return i;
        return null;
    }

    /// Forgets the document of `path` unless it has changes not saved, for
    /// the next `open` or `request` to read the file again.
    pub fn forgetSaved(self: *Documents, path: []const u8) void {
        for (self.failed.items, 0..) |f, i| if (std.mem.eql(u8, f.path, path)) {
            self.gpa.free(f.path);
            _ = self.failed.swapRemove(i);
            break;
        };
        const d = self.find(path) orelse return;
        if (d.buf.isModified()) return;
        self.close(d);
    }

    /// Closes `d`, its changes not wanted, nor the copy they came from.
    pub fn discard(self: *Documents, io: ?Io, d: *Document) Allocator.Error!void {
        if (io) |v| if (d.unfinished) try self.saver.forget(self.gpa, v, d.path);
        self.close(d);
    }

    /// Lets go of `d`, its changes not saved included.
    pub fn close(self: *Documents, d: *Document) void {
        const i = std.mem.findScalar(*Document, self.list.items, d) orelse return;
        _ = self.list.orderedRemove(i);
        self.destroy(d);
    }

    /// The document of `path`, read from the file if it is not open; one
    /// being read on a thread is waited for.
    pub fn open(self: *Documents, io: Io, path: []const u8) OpenError!*Document {
        if (self.find(path)) |d| return d;
        if (self.loadIndex(path)) |i| return self.take(io, self.loads.orderedRemove(i));
        const d = try self.adoptBuffer(path, try Load.read(self.gpa, io, path));
        d.stamp = .of(io, path);
        try self.lookBeside(io, d);
        return d;
    }

    /// The document of `path` if it is open or the file is small enough to
    /// read at once; else null while the file is read on a thread of its
    /// own, after which `poll` makes it a document. A read on a thread that
    /// failed gives its error until `forgetSaved`.
    pub fn request(self: *Documents, io: Io, path: []const u8) OpenError!?*Document {
        if (self.find(path)) |d| return d;
        if (self.isLoading(path)) return null;
        for (self.failed.items) |f| if (std.mem.eql(u8, f.path, path)) return f.why.toError();
        // a file that cannot be looked at is left to `open` to say why
        const stat = Io.Dir.cwd().statFile(io, path, .{}) catch return try self.open(io, path);
        if (stat.size < self.async_min_bytes) return try self.open(io, path);
        try self.loads.ensureUnusedCapacity(self.gpa, 1);
        const l = Load.start(self.gpa, io, path) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            // without a thread, it is read at once
            else => return try self.open(io, path),
        };
        self.loads.appendAssumeCapacity(l);
        return null;
    }

    /// Makes documents of the reads on threads that have ended, and keeps
    /// the failures of those that failed.
    pub fn poll(self: *Documents, io: ?Io) Allocator.Error!void {
        var i: usize = 0;
        while (i < self.loads.items.len) {
            const l = self.loads.items[i];
            if (!l.finished()) {
                i += 1;
                continue;
            }
            _ = self.loads.orderedRemove(i);
            _ = self.take(io, l) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => {},
            };
        }
    }

    /// The document `l` read, which it waits for; a failure is kept.
    fn take(self: *Documents, io: ?Io, l: *Load) OpenError!*Document {
        const done = l.finish();
        defer self.gpa.free(done.path);
        const buf = switch (done.result) {
            .buffer => |b| b,
            .unread => |why| {
                try self.failed.ensureUnusedCapacity(self.gpa, 1);
                self.failed.appendAssumeCapacity(.{ .path = try self.gpa.dupe(u8, done.path), .why = why });
                return why.toError();
            },
        };
        const d = try self.adoptBuffer(done.path, buf);
        if (io) |v| {
            d.stamp = .of(v, d.path);
            try self.lookBeside(v, d);
        }
        return d;
    }

    /// A document of `bytes`, which it takes, as the file `path`. `self`
    /// must not move afterward: the document keeps its queries.
    pub fn adopt(self: *Documents, path: []const u8, bytes: []u8) OpenError!*Document {
        return self.adoptBuffer(path, try text.Buffer.initFile(self.gpa, bytes));
    }

    /// A document of `buf`, which it takes, as the file `path`.
    pub fn adoptBuffer(self: *Documents, path: []const u8, buf: text.Buffer) Allocator.Error!*Document {
        var b = buf;
        errdefer b.deinit();
        try self.list.ensureUnusedCapacity(self.gpa, 1);
        const d = try self.gpa.create(Document);
        errdefer self.gpa.destroy(d);
        var opened: text.Snapshot = try .original(self.gpa, &b);
        errdefer opened.deinit(self.gpa);
        const own_path = try self.gpa.dupe(u8, path);
        self.made += 1;
        d.* = .{ .path = own_path, .id = self.made, .buf = b, .queries = &self.queries, .layers = .init(self.gpa), .opened = opened, .looked = self.look_beside };
        d.indent = text.whitespace.detectIndent(&d.buf);
        if (syntax.Language.fromPath(path)) |lang| {
            // a parser that cannot be made leaves the text plain
            d.syntax = syntax.Syntax.init(lang) catch null;
            d.buf.track_changes = d.syntax != null;
        }
        self.list.appendAssumeCapacity(d);
        if (self.places.fetchOrderedRemove(path)) |kv| {
            defer self.freePlace(kv.key, kv.value);
            try d.buf.setSelections(kv.value.selections, kv.value.primary);
        }
        return d;
    }

    /// Has the cursors of the file `path` at `selections` once it is read.
    pub fn addPlace(self: *Documents, path: []const u8, selections: []const text.Selection, primary: usize) Allocator.Error!void {
        if (selections.len == 0) return;
        if (self.places.fetchOrderedRemove(path)) |kv| self.freePlace(kv.key, kv.value);
        try self.places.ensureUnusedCapacity(self.gpa, 1);
        const own_path = try self.gpa.dupe(u8, path);
        errdefer self.gpa.free(own_path);
        self.places.putAssumeCapacity(own_path, .{ .selections = try self.gpa.dupe(text.Selection, selections), .primary = primary });
    }

    pub fn forgetPlaces(self: *Documents) void {
        for (self.places.keys(), self.places.values()) |k, v| self.freePlace(k, v);
        self.places.clearRetainingCapacity();
    }

    fn freePlace(self: *Documents, path: []const u8, place: Place) void {
        self.gpa.free(path);
        self.gpa.free(place.selections);
    }

    /// The document of `path` with `now`, a text that was not saved, over
    /// its file's as one step, or over nothing where there is no file or it
    /// cannot be read.
    pub fn restore(self: *Documents, io: ?Io, path: []const u8, now: []const u8) Allocator.Error!*Document {
        const d = try self.openOrEmpty(io, path);
        try self.putText(d, now);
        return d;
    }

    /// The document of `path`, an empty one where it cannot be read.
    pub fn openOrEmpty(self: *Documents, io: ?Io, path: []const u8) Allocator.Error!*Document {
        if (self.find(path)) |d| return d;
        if (io) |v| if (self.open(v, path)) |d| return d else |err| if (err == error.OutOfMemory) return error.OutOfMemory;
        return self.adoptBuffer(path, try .init(self.gpa));
    }

    /// Gives `d`, just read, the text of the copy beside its file, if a save
    /// of it did not end (#899).
    fn lookBeside(self: *Documents, io: Io, d: *Document) Allocator.Error!void {
        if (!self.look_beside) return;
        var arena: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena.deinit();
        const c = try Saver.beside(arena.allocator(), io, d.path) orelse return;
        // the write was done, only the copy was left
        if (try Saver.holds(arena.allocator(), io, d.path, c.bytes)) return self.saver.forget(self.gpa, io, d.path);
        const back = self.bring(io, d, &c) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidUtf16 => {
                d.beside = .unreadable;
                return;
            },
        };
        if (back) d.beside = .came_back;
    }

    /// Makes the text of the copy `c` `d`'s, not saved; false where it is
    /// what the file has.
    pub fn bring(self: *Documents, io: Io, d: *Document, c: *const Saver.Found) error{ OutOfMemory, InvalidUtf16 }!bool {
        var fresh = try text.Buffer.initFile(self.gpa, try self.gpa.dupe(u8, c.bytes));
        defer fresh.deinit();
        const now = try fresh.slice(self.gpa, .{ .max = fresh.len() });
        defer self.gpa.free(now);
        try self.putText(d, now);
        d.buf.format = fresh.format;
        d.stamp = .of(io, d.path);
        d.unfinished = true;
        if (d.buf.isModified()) return true;
        // only the encoding or the line ends differ, which no tab would show
        self.save(io, d) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return true,
        };
        return false;
    }

    /// Whether `d`'s text is `now`.
    pub fn holds(self: *const Documents, d: *const Document, now: []const u8) Allocator.Error!bool {
        if (d.buf.len() != now.len) return false;
        const here = try d.buf.slice(self.gpa, .{ .max = d.buf.len() });
        defer self.gpa.free(here);
        return std.mem.eql(u8, here, now);
    }

    /// Makes `now` `d`'s text: only the part that differs is replaced, as
    /// one step that undo takes back, so that the cursors before it stay.
    pub fn putText(self: *Documents, d: *Document, now: []const u8) Allocator.Error!void {
        const old = try d.buf.slice(self.gpa, .{ .max = d.buf.len() });
        defer self.gpa.free(old);
        const head = std.mem.findDiff(u8, old, now) orelse return;
        var tail: usize = 0;
        while (tail < old.len - head and tail < now.len - head and old[old.len - 1 - tail] == now[now.len - 1 - tail]) tail += 1;
        d.buf.replace(.{ .min = head, .max = old.len - tail }, now[head .. now.len - tail]) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            // the range is inside the text
            else => unreachable,
        };
        d.buf.closeStep();
    }

    /// Writes `d` to its file, in its encoding and line endings.
    pub fn save(self: *Documents, io: Io, d: *Document) SaveError!void {
        var out: Io.Writer.Allocating = .init(self.gpa);
        defer out.deinit();
        d.buf.write(&out.writer) catch |err| return switch (err) {
            error.WriteFailed => error.OutOfMemory,
            error.InvalidUtf8 => error.InvalidUtf8,
        };
        self.saver.save(self.gpa, io, d.path, out.written()) catch |err| {
            // what is there is this save's, not another program's
            if (err == error.CutShort or err == error.NotOnDisk) d.stamp = .of(io, d.path);
            return err;
        };
        d.stamp = .of(io, d.path);
        d.unfinished = false;
        try self.markSaved(d);
    }

    /// `d`'s text is its file's.
    fn markSaved(self: *Documents, d: *Document) Allocator.Error!void {
        d.buf.markSaved();
        const saved: text.Snapshot = try .take(self.gpa, &d.buf);
        if (d.saved) |*s| s.deinit(self.gpa);
        d.saved = saved;
        d.saves += 1;
    }

    /// Whether `d`'s file was written since it was read or saved; one gone
    /// or that cannot be looked at is not.
    pub fn changedOnDisk(self: *const Documents, io: Io, d: *Document) bool {
        _ = self;
        const now = Stamp.of(io, d.path) orelse return false;
        const was = d.stamp orelse {
            d.stamp = now;
            return false;
        };
        return now.size != was.size or now.mtime != was.mtime;
    }

    /// Whether `d`'s file holds the text `d` does; false where it cannot be
    /// read.
    pub fn sameOnDisk(self: *const Documents, io: Io, d: *const Document) bool {
        var fresh = Load.read(self.gpa, io, d.path) catch return false;
        defer fresh.deinit();
        if (fresh.len() != d.buf.len()) return false;
        const now = fresh.slice(self.gpa, .{ .max = fresh.len() }) catch return false;
        defer self.gpa.free(now);
        const here = d.buf.slice(self.gpa, .{ .max = d.buf.len() }) catch return false;
        defer self.gpa.free(here);
        return std.mem.eql(u8, now, here);
    }

    /// Keeps `d`'s text over its file's as it is now, until the file changes
    /// again.
    pub fn keep(self: *const Documents, io: Io, d: *Document) void {
        _ = self;
        d.stamp = .of(io, d.path);
    }

    /// Reads `d`'s file again into its buffer, its changes not saved given
    /// up (`putText`).
    pub fn reload(self: *Documents, io: Io, d: *Document) OpenError!void {
        var fresh = try Load.read(self.gpa, io, d.path);
        defer fresh.deinit();
        const now = try fresh.slice(self.gpa, .{ .max = fresh.len() });
        defer self.gpa.free(now);
        d.stamp = .of(io, d.path);
        d.buf.format = fresh.format;
        try self.putText(d, now);
        try self.markSaved(d);
    }
};
