//! The files and forms with changes not saved: what the window asks about
//! before it closes, or before the last tab showing one closes, and saving
//! or giving them up.

const std = @import("std");
const designer_view = @import("designer_view.zig");
const designs = @import("designs.zig");
const documents = @import("documents.zig");
const Frame = @import("Frame.zig");
const panels = @import("../ui/__root__.zig").panels;
const shown = @import("shown.zig");
const text_view = @import("text_view.zig");

const Allocator = std.mem.Allocator;
const basename = std.Io.Dir.path.basename;

/// What to do with the changes of a tab that closes.
pub const Answer = enum { save, discard };

/// The answer given for the tab `tab`, for its close to go on.
pub const CloseAnswer = struct { tab: panels.Panel.Id, answer: Answer };

/// A file or form with changes.
const Changed = union(enum) {
    document: *documents.Document,
    design: *designs.Entry,

    fn path(self: Changed) []const u8 {
        return switch (self) {
            .document => |d| d.path,
            .design => |e| e.path,
        };
    }
};

/// The question to ask before the window closes, in `arena`, naming what
/// has changes not saved; null when nothing has.
pub fn question(fr: *const Frame, arena: Allocator) Allocator.Error!?[]const u8 {
    var n: usize = 0;
    var name: []const u8 = "";
    for (fr.documents.list.items) |d| if (d.buf.isModified()) {
        n += 1;
        name = d.path;
    };
    for (fr.designs.list.items) |e| if (e.design()) |d| if (d.session.dirty()) {
        n += 1;
        name = e.path;
    };
    if (n == 0) return null;
    if (n == 1) return try ask(arena, name);
    return try arena.print("Save the changes to {d} files?", .{n});
}

fn ask(arena: Allocator, path: []const u8) Allocator.Error![]const u8 {
    return arena.print("Save the changes to {s}?", .{basename(path)});
}

/// Saves every file and form with changes. Returns whether all were saved;
/// the status bar says why one was not.
pub fn saveAll(fr: *Frame, arena: Allocator) Allocator.Error!bool {
    var all = true;
    for (fr.documents.list.items) |d| if (d.buf.isModified()) {
        all = try save(fr, .{ .document = d }, arena) and all;
    };
    for (fr.designs.list.items) |e| if (e.design()) |d| if (d.session.dirty()) {
        all = try save(fr, .{ .design = e }, arena) and all;
    };
    return all;
}

/// Saves `c`; returns whether it was, the status bar saying why not.
fn save(fr: *Frame, c: Changed, arena: Allocator) Allocator.Error!bool {
    const io = fr.io orelse return false;
    switch (c) {
        .document => |d| fr.documents.save(io, d) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidUtf8, error.CannotWrite => {
                fr.setStatus(try arena.print("{s} was not saved: {t}", .{ d.path, err }));
                return false;
            },
        },
        .design => |e| if (e.design()) |d| if (try d.save(io, arena)) |why| {
            fr.setStatus(why);
            return false;
        },
    }
    return true;
}

/// What only the tab `t` shows that has changes.
fn changedIn(fr: *Frame, t: *const panels.Tab) ?Changed {
    if (std.mem.eql(u8, t.view, text_view.name)) {
        const d = fr.documents.find(t.expr) orelse return null;
        if (!d.buf.isModified() or shown.textTabs(fr, d) != 1) return null;
        return .{ .document = d };
    }
    if (t.expr.len == 0 or !std.mem.eql(u8, t.view, designer_view.name)) return null;
    const e = fr.designs.find(t.expr) orelse return null;
    const d = e.design() orelse return null;
    if (!d.session.dirty() or shown.designerTabs(fr, e) != 1) return null;
    return .{ .design = e };
}

/// Whether closing the tab `id` waits: it is the last to show a file or
/// form with changes, and either no answer was given for it, `close_asked`
/// then naming it for the window to ask, or saving failed, the status bar
/// saying why. With the answer, saves the changes or gives them up.
pub fn holdClose(fr: *Frame, id: panels.Panel.Id, arena: Allocator) Allocator.Error!bool {
    const given = fr.close_answer;
    fr.close_answer = null;
    const t = fr.tree.tabFromId(id) orelse return false;
    const c = changedIn(fr, t) orelse return false;
    const answer = if (given) |g| if (g.tab == id) g.answer else null else null;
    switch (answer orelse {
        fr.close_asked = id;
        return true;
    }) {
        .save => return !try save(fr, c, arena),
        .discard => switch (c) {
            .document => |d| fr.documents.close(d),
            .design => |e| fr.designs.release(e),
        },
    }
    return false;
}

/// The question to ask before the tab `id` closes, in `arena`; null when
/// it shows nothing with changes that no other tab shows.
pub fn closeQuestion(fr: *Frame, id: panels.Panel.Id, arena: Allocator) Allocator.Error!?[]const u8 {
    const t = fr.tree.tabFromId(id) orelse return null;
    const c = changedIn(fr, t) orelse return null;
    return try ask(arena, c.path());
}

/// Closes the tab `id` with `answer`, or leaves it open without one.
pub fn answerClose(fr: *Frame, id: panels.Panel.Id, answer: ?Answer) Allocator.Error!void {
    const a = answer orelse return;
    fr.close_answer = .{ .tab = id, .answer = a };
    try fr.queue.push(@tagName(panels.commands.Kind.close_tab), .{ .tab = id });
}
