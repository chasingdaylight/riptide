//! The session of a window (#772; `docs/design.md`, "Reopening as it was
//! left"): opened with the project, written while the window is used and
//! when it closes, and given up for another project's. `kept.zig` says what
//! is in it, `Store.zig` has its file.
//!
//! What must hold: the file is written over only when all it had was taken,
//! or a copy of it is aside. Where neither can be, the window keeps
//! nothing, and asks about changes not saved when it closes.

const std = @import("std");
const file = @import("file.zig");
const kept = @import("kept.zig");
const project_commands = @import("../project_commands.zig");
const samePath = @import("../../project/__root__.zig").CompileCommands.samePath;
const settings_text = @import("../settings_text.zig");
const panels = @import("../../ui/__root__.zig").panels;
const Frame = @import("../Frame.zig");
const Job = @import("Job.zig");
const Store = @import("Store.zig");
const unfinished = @import("../unfinished.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;

const Session = @This();

/// The user file's setting: on unless it is 0 or `false`.
pub const setting_name = "restore_session";

/// How long the texts and tabs rest before they are written, how long that
/// is put off while they go on changing, and after a write that failed.
pub const rest_us = 2 * std.time.us_per_s;
pub const most_us = 10 * std.time.us_per_s;
const again_us = 30 * std.time.us_per_s;
/// A write is followed by as many times what it took without one.
const share = 20;
/// The frames after which a session opened is taken to be a good one.
const good_frames = 5;

gpa: Allocator,
/// `restore_session`.
on: bool = true,
/// The folder of the files (`Store.folderFor`), the window's string; none
/// where nothing can be kept.
folder: ?[]const u8 = null,
/// The project's, while this window has it.
store: ?Store = null,
job: ?*Job = null,
/// `keyOf` what the file has.
written_key: ?u64 = null,
/// Of the last frame, and since when it is that, and is not the file's.
seen_key: u64 = 0,
seen_us: u64 = 0,
changed_us: ?u64 = null,
/// Nothing is written before.
not_before_us: u64 = 0,
/// Whether the last write failed, which was said.
failed: bool = false,
/// The frames until `Store.opened`.
good_in: u8 = 0,
/// Whether all is written and the window goes.
closed: bool = false,

pub fn init(gpa: Allocator, user: ?[]const u8) Allocator.Error!Session {
    return .{ .gpa = gpa, .on = if (user) |text| try settings_text.readFlag(gpa, text, setting_name, true) else true };
}

/// The setting as config text; none for the default.
pub fn write(self: *const Session, gpa: Allocator) Allocator.Error![]u8 {
    return settings_text.writeFlag(gpa, setting_name, self.on, true);
}

pub fn deinit(self: *Session, io: ?Io) void {
    self.wait();
    if (self.store) |*s| if (io) |v| s.close(v) else s.forget();
}

/// Forgets the file without letting go of its lock, which another interface
/// has now (`saved/session.zig`).
pub fn letGo(self: *Session) void {
    if (self.store) |*s| s.forget();
    self.store = null;
}

/// Waits for the write that runs.
fn wait(self: *Session) void {
    const j = self.job orelse return;
    self.job = null;
    const done = j.finish();
    if (done.result == .written) self.written_key = done.key;
}

/// Opens the window's first project, `project` or the one used last, with
/// its session; `alone` for a file opened by itself, without a project.
pub fn begin(fr: *Frame, folder: ?[]const u8, project: ?[]const u8, alone: bool) Allocator.Error!void {
    const self = &fr.session;
    self.folder = folder;
    const io = fr.io orelse return;
    var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const last = if (project != null or alone or !self.on) null else if (folder) |f| try Store.newest(arena, io, f) else null;
    const before = if (fr.projects.recent.items.len != 0) try arena.dupe(u8, fr.projects.recent.items[0]) else "";
    var root = project orelse last orelse "";
    if (root.len != 0 and try project_commands.openFolder(fr, root)) {
        if (fr.projects.current) |p| root = p.root;
    }
    const had = try open(fr, arena, root, .window);
    // the panels in the user's file have the tabs of the project before
    if (!had and self.store != null and root.len != 0 and before.len != 0 and !samePath(root, before)) kept.closeFileTabs(fr);
}

/// Has the session of `root` for this window, and takes what it kept;
/// whether there was something. The status bar says what went wrong.
fn open(fr: *Frame, arena: Allocator, root: []const u8, how: kept.How) Allocator.Error!bool {
    const self = &fr.session;
    const io = fr.io orelse return false;
    const folder = self.folder orelse return false;
    if (!self.on) {
        if (try Store.exists(arena, io, folder, root)) fr.setStatus("This project has a session kept before restore_session was turned off; it may have changes not saved");
        return false;
    }
    self.store = Store.open(self.gpa, io, folder, root) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InUse => {
            fr.setStatus("Another window has this project's session: this one keeps none, and asks about changes when it closes");
            return false;
        },
        error.CannotOpen => {
            fr.setStatus("The session cannot be kept: its folder could not be written");
            return false;
        },
    };
    self.written_key = null;
    self.changed_us = null;
    self.not_before_us = 0;
    self.failed = false;
    const store = &(self.store orelse return false);
    const bytes = store.read(arena, io) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CannotRead => {
            store.blocked = true;
            fr.setStatus("The session kept could not be read; it stays as it is, and this window keeps none");
            return false;
        },
    } orelse return false;
    try take(fr, arena, store, bytes, how);
    return true;
}

/// Gives the frame what `bytes`, the file's, keep, and keeps them aside
/// where not all of it was taken.
fn take(fr: *Frame, arena: Allocator, store: *Store, bytes: []const u8, how: kept.How) Allocator.Error!void {
    const io = fr.io orelse return;
    const tried = try store.opening(arena, io);
    fr.session.good_in = good_frames;
    const got = try file.read(arena, bytes);
    // its texts first, then what cut saves of them left
    const docs = &fr.documents;
    const looks = docs.look_beside;
    docs.look_beside = false;
    var lost: std.ArrayList([]const u8) = .empty;
    try lost.appendSlice(arena, got.bad);
    switch (tried) {
        0 => try lost.appendSlice(arena, try kept.put(arena, fr, got.parts, how)),
        1 => {
            try lost.appendSlice(arena, try kept.put(arena, fr, got.parts, .texts));
            try lost.append(arena, "the rest, as the last start did not get far with it");
        },
        else => try lost.append(arena, "all of it, as two starts did not get far with it"),
    }
    docs.look_beside = looks;
    if (looks) try unfinished.besideSession(fr);
    if (lost.items.len == 0) return;
    const what = try std.mem.join(arena, ", ", lost.items);
    if (store.aside(arena, io, bytes)) |path| {
        fr.setStatus(try arena.print("Not reopened: {s}. The session is kept in {s}", .{ what, path }));
    } else |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CannotWrite => {
            store.blocked = true;
            fr.setStatus(try arena.print("Not reopened: {s}. The session stays as it is, and this window keeps none", .{what}));
        },
    }
}

/// Goes over from the project open to the one in `folder`: its session is
/// written and its files close, and those kept of the other open. From no
/// project, or where the session cannot be written, the files stay open.
pub fn change(fr: *Frame, folder: []const u8) Allocator.Error!void {
    const self = &fr.session;
    const io = fr.io orelse return;
    const before = if (fr.projects.named) if (fr.projects.current) |p| try self.gpa.dupe(u8, p.root) else null else null;
    defer if (before) |b| self.gpa.free(b);
    const was_kept = !busy(fr) and try keep(fr);
    if (!try project_commands.openFolder(fr, folder)) return;
    const root = if (fr.projects.current) |p| p.root else return;
    if (before) |b| if (samePath(b, root)) return;
    var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
    defer arena_state.deinit();
    const from_project = if (self.store) |s| s.root.len != 0 else false;
    if (was_kept and from_project) kept.closeFiles(fr);
    var old = self.store;
    self.store = null;
    defer if (old) |*s| s.close(io);
    _ = try open(fr, arena_state.allocator(), root, .files);
    // the files came along, and are the project's session's now
    if (old) |*s| if (was_kept and !from_project and self.store != null) if (try keep(fr)) s.remove(io);
}

/// Whether a form is in the middle of a drag, and cannot close.
fn busy(fr: *const Frame) bool {
    for (fr.designs.list.items) |e| if (e.design()) |d| if (d.busy) return true;
    return false;
}

/// Turns the setting on or off. Off, the window's file is deleted; on, one
/// there from before is kept aside, as the window has gone on without it.
pub fn turn(fr: *Frame, on: bool) Allocator.Error!void {
    const self = &fr.session;
    if (self.on == on) return;
    self.on = on;
    const io = fr.io orelse return;
    self.wait();
    if (!on) {
        if (self.store) |*s| {
            if (!s.blocked) s.remove(io);
            s.close(io);
        }
        self.store = null;
        self.good_in = 0;
        return;
    }
    const folder = self.folder orelse return fr.setStatus("Sessions are kept only for a settings file in your profile folder");
    const root = if (fr.projects.named) if (fr.projects.current) |p| p.root else "" else "";
    var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    self.store = Store.open(self.gpa, io, folder, root) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InUse => return fr.setStatus("Another window has this project's session"),
        error.CannotOpen => return fr.setStatus("The session cannot be kept: its folder could not be written"),
    };
    self.written_key = null;
    const store = &(self.store orelse return);
    const bytes = store.read(arena, io) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CannotRead => {
            store.blocked = true;
            return;
        },
    } orelse return;
    if (store.aside(arena, io, bytes)) |path| {
        fr.setStatus(try arena.print("The session kept before is in {s}", .{path}));
    } else |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CannotWrite => store.blocked = true,
    }
}

/// Writes the session now, and reads it again; whether all is kept, so that
/// nothing need be asked before the window closes.
pub fn keep(fr: *Frame) Allocator.Error!bool {
    const self = &fr.session;
    const io = fr.io orelse return false;
    self.wait();
    const store = &(self.store orelse return false);
    if (store.blocked) return false;
    var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const key = keyOf(fr);
    const what = try kept.take(arena, fr);
    const bytes = try Job.bytesOf(arena, store.root, &what);
    const good = if (Store.write(self.gpa, io, store.path, bytes)) good: {
        const back = store.read(arena, io) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.CannotRead => break :good false,
        } orelse break :good false;
        break :good std.mem.eql(u8, back, bytes);
    } else |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CannotWrite => false,
    };
    if (!good) return false;
    self.written_key = key;
    self.changed_us = null;
    self.failed = false;
    store.opened(io);
    self.good_in = 0;
    return true;
}

/// Follows the frame: writes the session once the texts and the tabs rest,
/// and now and then while they change.
pub fn follow(fr: *Frame, now_us: u64) Allocator.Error!void {
    const self = &fr.session;
    if (try unfinished.tell(fr)) fr.redrawIn(std.time.us_per_ms);
    const io = fr.io orelse return;
    if (self.good_in != 0) {
        self.good_in -= 1;
        if (self.good_in == 0) {
            if (self.store) |*s| s.opened(io);
        } else fr.redrawIn(std.time.us_per_ms);
    }
    if (self.job) |j| {
        // its end asks for a frame
        if (!j.finished()) return;
        self.job = null;
        const done = j.finish();
        self.not_before_us = now_us + done.took_us * share;
        switch (done.result) {
            .written => {
                self.written_key = done.key;
                self.failed = false;
            },
            .failed => notWritten(fr, now_us),
        }
    }
    const store = &(self.store orelse return);
    if (store.blocked) return;
    const key = keyOf(fr);
    if (self.written_key == key) {
        self.changed_us = null;
        return;
    }
    const since = self.changed_us orelse now_us;
    if (self.changed_us == null or key != self.seen_key) self.seen_us = now_us;
    self.changed_us = since;
    self.seen_key = key;
    const due = @max(@min(self.seen_us + rest_us, since + most_us), self.not_before_us);
    if (now_us < due) return fr.redrawIn(due - now_us);
    var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
    errdefer arena_state.deinit();
    const what = try kept.take(arena_state.allocator(), fr);
    self.job = Job.start(self.gpa, io, &arena_state, store, what, key, fr.projects.process_options.wake) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            arena_state.deinit();
            return notWritten(fr, now_us);
        },
    };
    self.changed_us = null;
}

/// Says that the session was not written, once until it is.
fn notWritten(fr: *Frame, now_us: u64) void {
    const self = &fr.session;
    self.not_before_us = now_us + again_us;
    if (!self.failed) fr.setStatus("The session could not be written: changes not saved would be lost in a crash");
    self.failed = true;
}

/// A number that changes with the texts and the tabs. Where the cursors are
/// is written with them.
fn keyOf(fr: *const Frame) u64 {
    var h: std.hash.Wyhash = .init(fr.documents.textsKey());
    var it: ?*panels.Panel = fr.tree.root;
    while (it) |p| : (it = p.nextPre(fr.tree.root)) {
        const selected = if (p.selected_tab) |t| t.id else 0;
        h.update(std.mem.asBytes(&[_]u64{ p.id, selected, @as(u32, @bitCast(p.pct_of_parent)) }));
        for (p.tabs.items) |t| {
            h.update(std.mem.asBytes(&[_]u64{ t.id, t.expr.len }));
            h.update(t.view);
            h.update(t.expr);
        }
    }
    h.update(std.mem.asBytes(&fr.tree.focused.id));
    return h.final();
}

pub const folderFor = Store.folderFor;
