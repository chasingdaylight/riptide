//! The files open in `riptide ui`: a buffer for each path, shared by the
//! tabs that show it, read when first asked for and written back by save.

const std = @import("std");
const text = @import("rstd").text;

const Allocator = std.mem.Allocator;
const Io = std.Io;

/// A file's buffer, by its path.
pub const Document = struct {
    path: []const u8,
    buf: text.Buffer,
};

/// What keeps a file from being read.
pub const OpenError = Allocator.Error || error{ FileNotFound, CannotRead, FileTooBig, InvalidUtf16 };
/// What keeps a file from being written.
pub const SaveError = Allocator.Error || error{ CannotWrite, InvalidUtf8 };

/// Files larger than this are not opened.
pub const max_bytes = 1 << 30;

pub const Documents = struct {
    gpa: Allocator,
    list: std.ArrayList(*Document) = .empty,

    pub fn init(gpa: Allocator) Documents {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *Documents) void {
        for (self.list.items) |d| self.destroy(d);
        self.list.deinit(self.gpa);
    }

    fn destroy(self: *Documents, d: *Document) void {
        d.buf.deinit();
        self.gpa.free(d.path);
        self.gpa.destroy(d);
    }

    /// The document of `path`, if it is open.
    pub fn find(self: *const Documents, path: []const u8) ?*Document {
        for (self.list.items) |d| if (std.mem.eql(u8, d.path, path)) return d;
        return null;
    }

    /// The document of `path`, read from the file if it is not open.
    pub fn open(self: *Documents, io: Io, path: []const u8) OpenError!*Document {
        if (self.find(path)) |d| return d;
        const bytes = Io.Dir.cwd().readFileAlloc(io, path, self.gpa, .limited(max_bytes)) catch |err| return switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            error.FileNotFound => error.FileNotFound,
            error.StreamTooLong => error.FileTooBig,
            else => error.CannotRead,
        };
        return self.adopt(path, bytes);
    }

    /// A document of `bytes`, which it takes, as the file `path`.
    pub fn adopt(self: *Documents, path: []const u8, bytes: []u8) OpenError!*Document {
        self.list.ensureUnusedCapacity(self.gpa, 1) catch |err| {
            self.gpa.free(bytes);
            return err;
        };
        var buf = try text.Buffer.initFile(self.gpa, bytes);
        errdefer buf.deinit();
        const d = try self.gpa.create(Document);
        errdefer self.gpa.destroy(d);
        d.* = .{ .path = try self.gpa.dupe(u8, path), .buf = buf };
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
    }
};
