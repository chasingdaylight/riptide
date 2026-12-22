//! The forms open in `riptide ui`: a design for each form, shared by the
//! tabs that show it, read when first asked for and written back by save.
//! A file that gives no form keeps why, so it is not read again each frame.

const std = @import("std");
const Design = @import("../designer/Design.zig");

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
    /// Called before a form goes, for what shows it to let go of it first.
    on_release: ?*const fn (*Design) void = null,

    pub fn init(gpa: Allocator) Designs {
        return .{ .gpa = gpa };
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

    /// The entry of the form that has the file `path`, read from its files
    /// if it is not open. `self` must not move while the design is shown.
    pub fn open(self: *Designs, io: Io, path: []const u8) Allocator.Error!*Entry {
        if (self.find(path)) |e| return e;
        try self.list.ensureUnusedCapacity(self.gpa, 1);
        const e = try self.gpa.create(Entry);
        errdefer self.gpa.destroy(e);
        const owned = try self.gpa.dupe(u8, path);
        errdefer self.gpa.free(owned);
        e.* = .{ .path = owned, .opened = try Design.open(self.gpa, io, path) };
        self.list.appendAssumeCapacity(e);
        return e;
    }

    /// Reads the form that has the file `path` again, unless it has changes
    /// not saved, keeping the place of an entry open so that what shows it
    /// shows the new form. Returns why the file gives no form, in `arena`,
    /// leaving an entry open as it was.
    pub fn reload(self: *Designs, io: Io, arena: Allocator, path: []const u8) Allocator.Error!?[]const u8 {
        const e = self.find(path) orelse {
            const new = try self.open(io, path);
            return switch (new.opened) {
                .design => null,
                .failed => |why| try arena.dupe(u8, why),
            };
        };
        const was = e.design() orelse {
            self.retry(e);
            return self.reload(io, arena, path);
        };
        if (was.session.dirty() or was.busy) return null;
        var fresh = try Design.open(self.gpa, io, e.path);
        switch (fresh) {
            // the surface sees a change
            .design => |*d| d.changes = was.changes +% 1,
            .failed => |why| {
                defer self.gpa.free(why);
                return try arena.dupe(u8, why);
            },
        }
        was.deinit();
        e.opened = fresh;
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
