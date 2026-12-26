//! The saves that did not end, as RIPTIDE or the computer stopped in the
//! middle (#894): what each was writing is in a copy (`Saver`), and comes
//! back at the next start as a text not saved, over what is left of its
//! file. Nothing is written without the user. RIPTIDE's own settings are
//! not among them: they are finished before they are read (`Saver.finish`).
//! A copy that lies beside its file, as the folder of the copies could not
//! be written, is found once that file is opened (#899).

const std = @import("std");
const documents = @import("documents.zig");
const file_tabs = @import("file_tabs.zig");
const project_mod = @import("../project/__root__.zig");
const shown = @import("shown.zig");
const Frame = @import("Frame.zig");
const Saver = @import("../saving/Saver.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const samePath = project_mod.CompileCommands.samePath;

/// Opens the texts of the copies found, after the session; from then on
/// each file opened is looked beside.
pub fn open(fr: *Frame) Allocator.Error!void {
    const io = fr.io orelse return;
    const docs = &fr.documents;
    var arena_state: std.heap.ArenaAllocator = .init(docs.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for (try docs.saver.found(arena, io)) |c| if (!isSettings(c.path)) try take(fr, arena, io, &c);
    try besideSession(fr);
    docs.look_beside = true;
}

/// Goes on with the documents of the interface before, which were looked
/// beside in it.
pub fn goOn(fr: *Frame) void {
    for (fr.documents.list.items) |d| d.looked = true;
    fr.documents.look_beside = true;
}

/// Looks beside the files of the documents a session gave.
pub fn besideSession(fr: *Frame) Allocator.Error!void {
    const io = fr.io orelse return;
    var arena_state: std.heap.ArenaAllocator = .init(fr.documents.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for (fr.documents.list.items) |d| {
        if (d.looked) continue;
        d.looked = true;
        if (documents.Stamp.of(io, d.path) == null) continue;
        if (try Saver.beside(arena, io, d.path)) |c| try take(fr, arena, io, &c);
    }
}

/// Says in the status bar what was found beside the files opened since the
/// last call; whether there was something.
pub fn tell(fr: *Frame) Allocator.Error!bool {
    var some = false;
    for (fr.documents.list.items) |d| {
        const what = d.beside;
        if (what == .nothing) continue;
        d.beside = .nothing;
        some = true;
        var arena: std.heap.ArenaAllocator = .init(fr.documents.gpa);
        defer arena.deinit();
        fr.setStatus(switch (what) {
            .nothing => unreachable,
            .came_back => try arena.allocator().print(came_back, .{d.path}),
            .unreadable => try arena.allocator().print("A save of {s} did not end; what it wrote is beside it, with the ending " ++ Saver.ending, .{d.path}),
        });
    }
    return some;
}

const came_back = "The last save of {s} did not end: its text is here, not saved";

/// Opens the text of the copy `c`.
fn take(fr: *Frame, arena: Allocator, io: Io, c: *const Saver.Found) Allocator.Error!void {
    const docs = &fr.documents;
    // the write was done, only the copy was left
    if (try Saver.holds(arena, io, c.path, c.bytes)) return docs.saver.forget(arena, io, c.path);
    const d = put(fr, io, c) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidUtf16 => return fr.setStatus(try arena.print("A save of {s} did not end; what it wrote is in {s}", .{ c.path, c.copy })),
    } orelse return;
    if (shown.textTabs(fr, d) == 0) try file_tabs.openFile(fr, d.path);
    fr.setStatus(try arena.print(came_back, .{c.path}));
}

/// The document with the text of `c`; null where the session's is later,
/// or the text is what the file has.
fn put(fr: *Frame, io: Io, c: *const Saver.Found) error{ OutOfMemory, InvalidUtf16 }!?*documents.Document {
    const docs = &fr.documents;
    const there = for (docs.list.items) |d| {
        if (samePath(d.path, c.path)) break d;
    } else null;
    if (there) |d| if (d.buf.isModified() and sessionAfter(fr, io, c.mtime)) {
        // what is there on the disk is that save's
        d.stamp = .of(io, d.path);
        d.unfinished = true;
        return null;
    };
    const d = there orelse try docs.openOrEmpty(io, c.path);
    return if (try docs.bring(io, d, c)) d else null;
}

/// Whether the session taken was written after `t`.
fn sessionAfter(fr: *const Frame, io: Io, t: Io.Timestamp) bool {
    const store = &(fr.session.store orelse return false);
    const st = Io.Dir.cwd().statFile(io, store.path, .{}) catch return false;
    return st.mtime.nanoseconds > t.nanoseconds;
}

fn isSettings(path: []const u8) bool {
    return std.mem.endsWith(u8, path, ".riptide_user") or std.ascii.eqlIgnoreCase(Io.Dir.path.basename(path), project_mod.Settings.file_name);
}

/// Deletes the copies of the texts that came back, once the window closes
/// with them in its session, or not wanted.
pub fn forget(fr: *Frame) Allocator.Error!void {
    const io = fr.io orelse return;
    for (fr.documents.list.items) |d| if (d.unfinished) {
        try fr.documents.saver.forget(fr.documents.gpa, io, d.path);
        d.unfinished = false;
    };
}
