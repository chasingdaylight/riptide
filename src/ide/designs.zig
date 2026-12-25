//! The forms open in `riptide ui`: a design for each form, shared by the
//! tabs that show it, tied to the documents of its files (#146), which a
//! text tab of one of them shows as it is. A file that gives no form keeps
//! why, so it is not read again each frame.

const std = @import("std");
const text = @import("rstd").text;
const Design = @import("../designer/Design.zig");
const Saved = @import("../designer/Saved.zig");
const Steps = @import("../designer/Steps.zig");
const documents = @import("documents.zig");
const form_files = @import("../code/files.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;

/// A form, or why the file a tab names gives none, by that file's path.
pub const Entry = struct {
    path: []const u8,
    opened: Design.Opened,

    /// The design, unless the file gave none.
    pub fn design(self: *Entry) ?*Design {
        return switch (self.opened) {
            .design => |*d| d,
            .failed => null,
        };
    }

    /// Whether `file` is this entry's path or one of its form's files.
    pub fn hasFile(self: *const Entry, file: []const u8) bool {
        if (std.mem.eql(u8, self.path, file)) return true;
        return switch (self.opened) {
            .design => |*d| d.hasFile(file),
            .failed => false,
        };
    }
};

pub const Designs = struct {
    gpa: Allocator,
    list: std.ArrayList(*Entry) = .empty,
    /// The files open, whose buffers the forms are tied to.
    docs: *documents.Documents,
    /// Called before a form goes, for what shows it to let go of it first.
    on_release: ?*const fn (*Design) void = null,

    pub fn init(gpa: Allocator, docs: *documents.Documents) Designs {
        return .{ .gpa = gpa, .docs = docs };
    }

    pub fn deinit(self: *Designs) void {
        for (self.list.items) |e| self.destroy(e);
        self.list.deinit(self.gpa);
    }

    fn destroy(self: *Designs, e: *Entry) void {
        if (self.on_release) |call| if (e.design()) |d| call(d);
        switch (e.opened) {
            .design => |*d| d.deinit(),
            .failed => |message| self.gpa.free(message),
        }
        self.gpa.free(e.path);
        self.gpa.destroy(e);
    }

    /// The entry of the form that has the file `path`, if it is open.
    pub fn find(self: *const Designs, path: []const u8) ?*Entry {
        for (self.list.items) |e| if (e.hasFile(path)) return e;
        return null;
    }

    /// The entry of the form that has the file `path`, read from the
    /// documents of its files if it is not open. `self` must not move
    /// while the design is shown.
    pub fn open(self: *Designs, io: Io, path: []const u8) Allocator.Error!*Entry {
        if (self.find(path)) |e| return e;
        try self.list.ensureUnusedCapacity(self.gpa, 1);
        const e = try self.gpa.create(Entry);
        errdefer self.gpa.destroy(e);
        const owned = try self.gpa.dupe(u8, path);
        errdefer self.gpa.free(owned);
        e.* = .{ .path = owned, .opened = try self.openDesign(io, path) };
        self.list.appendAssumeCapacity(e);
        return e;
    }

    /// Opens the form `path` as `saved` has it, tied to the documents of its
    /// files, which are open.
    pub fn restore(self: *Designs, path: []const u8, saved: *const Saved) Saved.Error!void {
        if (self.find(path) != null) return error.BadSaved;
        var arena: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena.deinit();
        const where = form_files.paths(arena.allocator(), saved.file) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.NotAFormFile => return error.BadSaved,
        };
        var buffers: Steps.Buffers = .{ null, null };
        for (where.paths, &buffers) |p, *buf| if (p.len != 0) {
            const d = self.docs.find(p) orelse return error.BadSaved;
            buf.* = &d.buf;
        };
        try self.list.ensureUnusedCapacity(self.gpa, 1);
        const owned = try self.gpa.dupe(u8, path);
        errdefer self.gpa.free(owned);
        const e = try self.gpa.create(Entry);
        errdefer self.gpa.destroy(e);
        e.* = .{ .path = owned, .opened = .{ .design = try saved.make(self.gpa, buffers) } };
        self.list.appendAssumeCapacity(e);
    }

    /// The design of the form in the documents of the files of `path`;
    /// a form whose file is not there is new, its files the template's
    /// until it is saved.
    fn openDesign(self: *Designs, io: Io, path: []const u8) Allocator.Error!Design.Opened {
        var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const where = form_files.paths(arena, path) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.NotAFormFile => return Design.open(self.gpa, path, .{ null, null }),
        };
        const first = where.paths[0];
        const new = self.docs.find(first) == null and if (Io.Dir.cwd().access(io, first, .{})) false else |_| true;
        const fresh = if (new) try form_files.new(arena, &where) else null;
        var buffers: Steps.Buffers = .{ null, null };
        for (where.paths, &buffers, 0..) |p, *buf, i| {
            if (p.len == 0) continue;
            const d = if (fresh) |f| try self.adopt(p, f.texts[i]) else self.docs.open(io, p) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return .{ .failed = try self.gpa.print("{s} could not be read: {t}", .{ p, err }) },
            };
            buf.* = &d.buf;
        }
        return Design.open(self.gpa, path, buffers);
    }

    /// The document of `path`, or one of `bytes` when it is not open.
    fn adopt(self: *Designs, path: []const u8, bytes: []const u8) Allocator.Error!*documents.Document {
        if (self.docs.find(path)) |d| return d;
        const own = try self.gpa.dupe(u8, bytes);
        return self.docs.adopt(path, own) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            // UTF-8 the writer wrote
            else => std.debug.panic("a form's template is not a text: {t}", .{err}),
        };
    }

    /// Reads again each form whose files' texts changed (`Design.sync`);
    /// returns why a change of one was not made, if one was not since.
    pub fn sync(self: *Designs) Allocator.Error!?[]const u8 {
        var why: ?[]const u8 = null;
        for (self.list.items) |e| if (e.design()) |d| {
            try d.sync();
            if (d.session.refused) |r| why = r;
            d.session.refused = null;
        };
        return why;
    }

    /// Whether a form is tied to `buf`.
    pub fn uses(self: *const Designs, buf: *const text.Buffer) bool {
        for (self.list.items) |e| if (e.design()) |d| if (d.session.link) |*l| for (l.buffers) |b| if (b) |x| {
            if (x == buf) return true;
        };
        return false;
    }

    /// The form tied to `buf`, and which of its files that is.
    pub fn ofBuffer(self: *const Designs, buf: *const text.Buffer) ?struct { design: *Design, part: usize } {
        for (self.list.items) |e| if (e.design()) |d| if (d.session.link) |*l| for (l.buffers, 0..) |b, part| if (b) |x| {
            if (x == buf) return .{ .design = d, .part = part };
        };
        return null;
    }

    /// Names `e` by `path`, the form having moved there.
    pub fn rename(self: *Designs, e: *Entry, path: []const u8) Allocator.Error!void {
        const owned = try self.gpa.dupe(u8, path);
        self.gpa.free(e.path);
        e.path = owned;
    }

    /// Forgets a file that gave no form, for the next `open` to read it again.
    pub fn retry(self: *Designs, e: *Entry) void {
        if (e.opened != .failed) return;
        self.release(e);
    }

    /// Lets go of `e`, its form's changes not saved included.
    pub fn release(self: *Designs, e: *Entry) void {
        const i = std.mem.findScalar(*Entry, self.list.items, e) orelse return;
        _ = self.list.orderedRemove(i);
        self.destroy(e);
    }
};
