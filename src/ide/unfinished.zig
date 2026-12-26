//! The saves that did not end, as RIPTIDE or the computer stopped in the
//! middle (#894): what each was writing is in a copy (`Saver`), and comes
//! back at the next start as a text not saved, over what is left of its
//! file. Nothing is written without the user. RIPTIDE's own settings are
//! not among them: they are finished before they are read (`Saver.finish`).

const std = @import("std");
const text = @import("rstd").text;
const documents = @import("documents.zig");
const file_tabs = @import("file_tabs.zig");
const project_mod = @import("../project/__root__.zig");
const shown = @import("shown.zig");
const Frame = @import("Frame.zig");
const Saver = @import("../saving/Saver.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const samePath = project_mod.CompileCommands.samePath;

/// Opens the texts of the copies found, after the session.
pub fn open(fr: *Frame) Allocator.Error!void {
    const io = fr.io orelse return;
    const docs = &fr.documents;
    var arena_state: std.heap.ArenaAllocator = .init(docs.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for (try docs.saver.found(arena, io)) |c| {
        if (isSettings(c.path)) continue;
        // the write was done, only the copy was left
        if (try Saver.holds(arena, io, c.path, c.bytes)) {
            try docs.saver.forget(arena, io, c.path);
            continue;
        }
        const d = put(fr, io, &c) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidUtf16 => {
                fr.setStatus(try arena.print("A save of {s} did not end; what it wrote is in {s}", .{ c.path, c.copy }));
                continue;
            },
        } orelse continue;
        if (shown.textTabs(fr, d) == 0) try file_tabs.openFile(fr, d.path);
        fr.setStatus(try arena.print("The last save of {s} did not end: its text is here, not saved", .{c.path}));
    }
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
    var fresh = try text.Buffer.initFile(docs.gpa, try docs.gpa.dupe(u8, c.bytes));
    defer fresh.deinit();
    const now = try fresh.slice(docs.gpa, .{ .max = fresh.len() });
    defer docs.gpa.free(now);
    const d = there orelse try docs.restore(io, c.path, now);
    try docs.putText(d, now);
    d.buf.format = fresh.format;
    d.stamp = .of(io, d.path);
    d.unfinished = true;
    if (d.buf.isModified()) return d;
    // only the encoding or the line ends differ, which no tab would show
    docs.save(io, d) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return d,
    };
    return null;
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
