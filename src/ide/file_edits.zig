//! Edits to several files at once, as renaming, a code action or replacing
//! in files makes them: each file's edits one step of its history, a tab
//! opened for a file not open, and a form's file shown as text first,
//! since the designer reads its form from the files (#225).

const std = @import("std");
const rstd = @import("rstd");
const file_tabs = @import("file_tabs.zig");
const Document = @import("documents.zig").Document;
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Replacement = rstd.text.Replacement;

/// Whether a form of `paths` has changes not saved, which keeps them all
/// from being edited; the status bar then says so, naming `what` edits.
pub fn formUnsaved(fr: *Frame, arena: Allocator, paths: []const []const u8, what: []const u8) Allocator.Error!bool {
    for (paths) |p| {
        const e = fr.designs.find(p) orelse continue;
        if (file_tabs.unsavedForm(e)) |d| {
            fr.setStatus(try arena.print("Save {s} first: the {s} changes its files.", .{ std.Io.Dir.path.basename(d.sourcePath()), what }));
            return true;
        }
    }
    return false;
}

/// The document of `path` to edit, opened in a tab if no tab shows it, a
/// form's as text; null where the file cannot be read.
pub fn document(fr: *Frame, arena: Allocator, io: std.Io, path: []const u8) Allocator.Error!?*Document {
    if (fr.designs.find(path)) |e| try file_tabs.formAsText(fr, e, arena);
    if (try openDocument(fr, arena, io, path)) |d| return d;
    const d = fr.documents.open(io, path) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return null,
    };
    try file_tabs.openFile(fr, d.path);
    return d;
}

/// The open document of `path`, named as it is or otherwise: relative to the
/// current folder or absolute.
pub fn openDocument(fr: *Frame, arena: Allocator, io: std.Io, path: []const u8) Allocator.Error!?*Document {
    if (fr.documents.find(path)) |d| return d;
    const want = try fr.projects.absolute(arena, io, path);
    for (fr.documents.list.items) |d| {
        if (std.mem.eql(u8, try fr.projects.absolute(arena, io, d.path), want)) return d;
    }
    return null;
}

/// Makes `reps` in `doc` as one step, in order of their places; false,
/// changing nothing, where they overlap or fall outside the text.
pub fn apply(doc: *Document, reps: []Replacement) Allocator.Error!bool {
    std.mem.sort(Replacement, reps, {}, struct {
        fn lt(_: void, x: Replacement, y: Replacement) bool {
            return x.range.min < y.range.min;
        }
    }.lt);
    doc.buf.edit(reps, null, 0, .other) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.RangeOutsideText, error.RangesOverlap => return false,
    };
    return true;
}
