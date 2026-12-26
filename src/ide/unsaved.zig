//! The files and forms with changes not saved: what the window asks about
//! before it closes, or before the last tab showing one closes, and saving
//! or giving them up.

const std = @import("std");
const designer_view = @import("designer_view.zig");
const designs = @import("designs.zig");
const form_resources = @import("form_resources.zig");
const documents = @import("documents.zig");
const Frame = @import("Frame.zig");
const ui = @import("../ui/__root__.zig");
const panels = ui.panels;
const text_view = @import("text_view.zig");
const whitespace = @import("whitespace.zig");

const Allocator = std.mem.Allocator;
const basename = std.Io.Dir.path.basename;

/// What to do with the changes of a tab that closes.
pub const Answer = enum { save, discard };

/// The answer given for `closing`, for it to go on.
pub const CloseAnswer = struct { closing: Closing, answer: Answer };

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
    for (fr.documents.list.items) |d| if (own(fr, d)) {
        n += 1;
        name = d.path;
    };
    for (fr.designs.list.items) |e| if (e.design()) |d| if (d.dirty()) {
        n += 1;
        name = e.path;
    };
    if (n == 0) return null;
    if (n == 1) return try ask(arena, name);
    return try arena.print("Save the changes to {d} files?", .{n});
}

/// Whether `d` has changes not saved that are its own, not a form's, whose
/// files are asked about as one.
fn own(fr: *const Frame, d: *const documents.Document) bool {
    return d.buf.isModified() and !fr.designs.uses(&d.buf);
}

fn ask(arena: Allocator, path: []const u8) Allocator.Error![]const u8 {
    return arena.print("Save the changes to {s}?", .{basename(path)});
}

/// Saves every file and form with changes. Returns whether all were saved;
/// the status bar says why one was not.
pub fn saveAll(fr: *Frame, arena: Allocator) Allocator.Error!bool {
    var all = true;
    for (fr.documents.list.items) |d| if (own(fr, d)) {
        all = try save(fr, .{ .document = d }, arena) and all;
    };
    for (fr.designs.list.items) |e| if (e.design()) |d| if (d.dirty()) {
        all = try save(fr, .{ .design = e }, arena) and all;
    };
    return all;
}

/// Saves `c`; returns whether it was, the status bar saying why not.
fn save(fr: *Frame, c: Changed, arena: Allocator) Allocator.Error!bool {
    const io = fr.io orelse return false;
    switch (c) {
        .document => |d| {
            try whitespace.beforeSave(fr, d, null);
            fr.documents.save(io, d) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => |e| {
                    fr.setStatus(try arena.print("{s} was not saved: {s}", .{ d.path, documents.notSaved(e) }));
                    return false;
                },
            };
        },
        .design => |e| if (e.design()) |d| if (try form_resources.save(fr, d, io, arena)) |why| {
            fr.setStatus(why);
            return false;
        },
    }
    // the Files view shows a file written anew
    fr.projects.markStale();
    return true;
}

/// A close that may wait for an answer: of a tab, of a panel with what it
/// holds, or of every panel (`reset_to_default_panels`).
pub const Closing = union(enum) {
    tab: panels.Panel.Id,
    panel: panels.Panel.Id,
    all,

    /// Whether the close takes the tab `t` with it.
    fn takes(self: Closing, tree: *const panels.Tree, t: *const panels.Tab) bool {
        return switch (self) {
            .tab => |id| t.id == id,
            .panel => |id| {
                const p = tree.panelFromId(id) orelse return false;
                // the root does not close
                if (p.parent == null) return false;
                var it: ?*const panels.Panel = t.panel;
                while (it) |q| : (it = q.parent) if (q == p) return true;
                return false;
            },
            .all => true,
        };
    }

    fn eql(a: Closing, b: Closing) bool {
        return std.meta.eql(a, b);
    }
};

fn shows(t: *const panels.Tab, c: Changed) bool {
    return switch (c) {
        .document => |d| std.mem.eql(u8, t.view, text_view.name) and std.mem.eql(u8, t.expr, d.path),
        .design => |e| t.expr.len != 0 and (std.mem.eql(u8, t.view, designer_view.name) or std.mem.eql(u8, t.view, text_view.name)) and e.hasFile(t.expr),
    };
}

/// The files and forms with changes that only tabs `closing` takes show,
/// in `arena`.
fn changedIn(fr: *Frame, closing: Closing, arena: Allocator) Allocator.Error![]Changed {
    var out: std.ArrayList(Changed) = .empty;
    for (fr.documents.list.items) |d| if (own(fr, d)) {
        const c: Changed = .{ .document = d };
        if (takenAll(fr, closing, c)) try out.append(arena, c);
    };
    for (fr.designs.list.items) |e| if (e.design()) |d| if (d.dirty()) {
        const c: Changed = .{ .design = e };
        if (takenAll(fr, closing, c)) try out.append(arena, c);
    };
    return out.items;
}

/// Whether `closing` takes a tab showing `c` and leaves none.
fn takenAll(fr: *Frame, closing: Closing, c: Changed) bool {
    var taken = false;
    var it: ?*panels.Panel = fr.tree.root;
    while (it) |p| : (it = p.nextPre(fr.tree.root)) for (p.tabs.items) |t| {
        if (!shows(t, c)) continue;
        if (!closing.takes(fr.tree, t)) return false;
        taken = true;
    };
    return taken;
}

/// Whether `closing` waits: its tabs are the last to show files or forms
/// with changes, and either no answer was given for it, `close_asked` then
/// naming it for the window to ask, or saving failed, the status bar
/// saying why. With the answer, saves the changes or gives them up.
pub fn holdClose(fr: *Frame, closing: Closing, arena: Allocator) Allocator.Error!bool {
    const given = fr.close_answer;
    fr.close_answer = null;
    const changed = try changedIn(fr, closing, arena);
    if (changed.len == 0) return false;
    const answer = if (given) |g| if (g.closing.eql(closing)) g.answer else null else null;
    switch (answer orelse {
        fr.close_asked = closing;
        return true;
    }) {
        .save => {
            var all = true;
            for (changed) |c| all = try save(fr, c, arena) and all;
            return !all;
        },
        .discard => for (changed) |c| switch (c) {
            .document => |d| try fr.documents.discard(fr.io, d),
            .design => |e| {
                // the form's files go with it
                var paths: [2][]const u8 = .{ "", "" };
                if (e.design()) |d| if (d.where) |w| for (w.paths, &paths) |p, *keep| {
                    keep.* = try arena.dupe(u8, p);
                };
                fr.designs.release(e);
                for (paths) |p| if (p.len != 0) if (fr.documents.find(p)) |d| try fr.documents.discard(fr.io, d);
            },
        },
    }
    return false;
}

/// The question to ask before `closing`, in `arena`, naming the file or
/// counting them; null when it takes nothing with changes that a tab it
/// leaves shows.
pub fn closeQuestion(fr: *Frame, closing: Closing, arena: Allocator) Allocator.Error!?[]const u8 {
    const changed = try changedIn(fr, closing, arena);
    return switch (changed.len) {
        0 => null,
        1 => try ask(arena, changed[0].path()),
        else => try arena.print("Save the changes to {d} files?", .{changed.len}),
    };
}

/// Goes on with `closing` with `answer`, or leaves everything open without one.
pub fn answerClose(fr: *Frame, closing: Closing, answer: ?Answer) Allocator.Error!void {
    const a = answer orelse return;
    fr.close_answer = .{ .closing = closing, .answer = a };
    const Kind = panels.commands.Kind;
    switch (closing) {
        .tab => |id| try fr.queue.push(@tagName(Kind.close_tab), .{ .tab = id }),
        .panel => |id| try fr.queue.push(@tagName(Kind.close_panel), .{ .panel = id }),
        .all => try fr.queue.push(@tagName(Kind.reset_to_default_panels), .{}),
    }
}

/// The close the command `c` makes, if it closes tabs.
pub fn closingOf(c: ui.commands.Cmd) ?Closing {
    const kind = std.meta.stringToEnum(panels.commands.Kind, c.name) orelse return null;
    return switch (kind) {
        .close_tab => .{ .tab = c.regs.tab },
        .close_panel => .{ .panel = c.regs.panel },
        .reset_to_default_panels => .all,
        else => null,
    };
}
