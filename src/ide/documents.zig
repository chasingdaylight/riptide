//! The files open in `riptide ui`: a buffer for each path, shared by the
//! tabs that show it, read when first asked for and written back by save.
//! A large file asked for by `request` is read on a thread of its own, and
//! becomes a document at the first `poll` after its read ends; until then
//! `find` does not see it.

const std = @import("std");
const text = @import("rstd").text;
const editor = @import("../ui/__root__.zig").editor;
const syntax = @import("../syntax/__root__.zig");
const Load = @import("Load.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;

/// A file's buffer, by its path.
pub const Document = struct {
    path: []const u8,
    buf: text.Buffer,
    /// The syntax of a file in a language the editor knows.
    syntax: ?syntax.Syntax = null,
    /// The documents' queries.
    queries: *syntax.Queries,
    /// The folds of the text at the buffer's version `folds_version`.
    folds: []editor.Fold = &.{},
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
};

/// What keeps a file from being read.
pub const OpenError = Allocator.Error || error{ FileNotFound, CannotRead, FileTooBig, InvalidUtf16 };
/// What keeps a file from being written.
pub const SaveError = Allocator.Error || error{ CannotWrite, InvalidUtf8 };

/// Files larger than this are not opened.
pub const max_bytes = 1 << 30;

/// A file whose read on a thread failed.
const Failure = struct { path: []u8, err: OpenError };

pub const Documents = struct {
    gpa: Allocator,
    list: std.ArrayList(*Document) = .empty,
    queries: syntax.Queries,
    /// The files being read on threads of their own.
    loads: std.ArrayList(*Load) = .empty,
    /// The reads on a thread that failed, kept so that they are not tried
    /// again at each frame; `forgetSaved` lets one be tried again.
    failed: std.ArrayList(Failure) = .empty,
    /// Files at least this large are read by `request` on a thread of
    /// their own.
    async_min_bytes: u64 = 1 << 20,

    /// `gpa` must be one that two threads may use at once.
    pub fn init(gpa: Allocator) Documents {
        return .{ .gpa = gpa, .queries = .init(gpa) };
    }

    /// Waits for the reads still running.
    pub fn deinit(self: *Documents) void {
        for (self.loads.items) |l| {
            var done = l.finish();
            if (done.result) |*b| b.deinit() else |_| {}
            self.gpa.free(done.path);
        }
        self.loads.deinit(self.gpa);
        for (self.failed.items) |f| self.gpa.free(f.path);
        self.failed.deinit(self.gpa);
        for (self.list.items) |d| self.destroy(d);
        self.list.deinit(self.gpa);
        self.queries.deinit();
    }

    fn destroy(self: *Documents, d: *Document) void {
        d.opened.deinit(self.gpa);
        if (d.saved) |*s| s.deinit(self.gpa);
        if (d.syntax) |*s| s.deinit();
        self.gpa.free(d.folds);
        d.buf.deinit();
        self.gpa.free(d.path);
        self.gpa.destroy(d);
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
        if (self.loadIndex(path)) |i| return self.take(self.loads.orderedRemove(i));
        return self.adoptBuffer(path, try Load.read(self.gpa, io, path));
    }

    /// The document of `path` if it is open or the file is small enough to
    /// read at once; else null while the file is read on a thread of its
    /// own, after which `poll` makes it a document. A read on a thread that
    /// failed gives its error until `forgetSaved`.
    pub fn request(self: *Documents, io: Io, path: []const u8) OpenError!?*Document {
        if (self.find(path)) |d| return d;
        if (self.isLoading(path)) return null;
        for (self.failed.items) |f| if (std.mem.eql(u8, f.path, path)) return f.err;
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
    pub fn poll(self: *Documents) Allocator.Error!void {
        var i: usize = 0;
        while (i < self.loads.items.len) {
            const l = self.loads.items[i];
            if (!l.finished()) {
                i += 1;
                continue;
            }
            _ = self.loads.orderedRemove(i);
            _ = self.take(l) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => {},
            };
        }
    }

    /// The document `l` read, which it waits for; a failure is kept.
    fn take(self: *Documents, l: *Load) OpenError!*Document {
        const done = l.finish();
        defer self.gpa.free(done.path);
        const buf = done.result catch |err| {
            try self.failed.ensureUnusedCapacity(self.gpa, 1);
            self.failed.appendAssumeCapacity(.{ .path = try self.gpa.dupe(u8, done.path), .err = err });
            return err;
        };
        return self.adoptBuffer(done.path, buf);
    }

    /// A document of `bytes`, which it takes, as the file `path`. `self`
    /// must not move afterward: the document keeps its queries.
    pub fn adopt(self: *Documents, path: []const u8, bytes: []u8) OpenError!*Document {
        return self.adoptBuffer(path, try text.Buffer.initFile(self.gpa, bytes));
    }

    /// A document of `buf`, which it takes, as the file `path`.
    fn adoptBuffer(self: *Documents, path: []const u8, buf: text.Buffer) Allocator.Error!*Document {
        var b = buf;
        errdefer b.deinit();
        try self.list.ensureUnusedCapacity(self.gpa, 1);
        const d = try self.gpa.create(Document);
        errdefer self.gpa.destroy(d);
        var opened: text.Snapshot = try .original(self.gpa, &b);
        errdefer opened.deinit(self.gpa);
        const own_path = try self.gpa.dupe(u8, path);
        d.* = .{ .path = own_path, .buf = b, .queries = &self.queries, .opened = opened };
        d.indent = text.whitespace.detectIndent(&d.buf);
        if (syntax.Language.fromPath(path)) |lang| {
            // a parser that cannot be made leaves the text plain
            d.syntax = syntax.Syntax.init(lang) catch null;
            d.buf.track_changes = d.syntax != null;
        }
        self.list.appendAssumeCapacity(d);
        return d;
    }

    /// Writes `d` to its file, in its encoding and line endings.
    pub fn save(self: *Documents, io: Io, d: *Document) SaveError!void {
        var out: Io.Writer.Allocating = .init(self.gpa);
        defer out.deinit();
        d.buf.write(&out.writer) catch |err| return switch (err) {
            error.WriteFailed => error.OutOfMemory,
            error.InvalidUtf8 => error.InvalidUtf8,
        };
        Io.Dir.cwd().writeFile(io, .{ .sub_path = d.path, .data = out.written() }) catch return error.CannotWrite;
        d.buf.markSaved();
        const saved: text.Snapshot = try .take(self.gpa, &d.buf);
        if (d.saved) |*s| s.deinit(self.gpa);
        d.saved = saved;
        d.saves += 1;
    }
};
