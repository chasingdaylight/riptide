//! The open texts and forms as plain data, for the interface's next code
//! to make them from again (#786; `docs/design.md`, "The written form of
//! the state"): the documents with their undo trees (rstd's `text.Saved`),
//! and the designs with theirs (`designer/Saved.zig`), tied to the
//! documents of their files again. Files being read, those that could not
//! be and forms that gave none are not kept: what shows them asks again.

const std = @import("std");
const text = @import("rstd").text;
const designer = @import("../../designer/__root__.zig");
const designs_mod = @import("../designs.zig");
const documents = @import("../documents.zig");

const Allocator = std.mem.Allocator;

/// `documents.Document`.
pub const Document = struct {
    path: []const u8 = "",
    id: u64 = 0,
    text: text.Saved = .{},
    /// The text as read and as last saved; null where it was not.
    opened: []const text.Saved.Piece = &.{},
    saved: ?[]const text.Saved.Piece = null,
    saves: u64 = 0,
    stamp: ?documents.Stamp = null,
    unfinished: bool = false,
    indent: ?text.whitespace.Indent = null,
};

/// The cursors of a file not read yet (`documents.Place`).
pub const Place = struct { path: []const u8 = "", selections: []const text.Selection = &.{}, primary: usize = 0 };

pub const Documents = struct {
    list: []const Document = &.{},
    made: u64 = 0,
    places: []const Place = &.{},
};

/// `designs.Entry`, of a form that is open.
pub const Design = struct {
    /// The path the form was opened by.
    path: []const u8 = "",
    design: designer.Saved = .{},
};

pub const Designs = struct { list: []const Design = &.{} };

/// `docs` as data in `arena`; the texts' bytes are the buffers' own.
pub fn takeDocuments(arena: Allocator, docs: *const documents.Documents) Allocator.Error!Documents {
    const list = try arena.alloc(Document, docs.list.items.len);
    for (docs.list.items, list) |d, *to| to.* = try takeDocument(arena, d);
    const places = try arena.alloc(Place, docs.places.count());
    for (places, docs.places.keys(), docs.places.values()) |*to, path, p| to.* = .{ .path = path, .selections = p.selections, .primary = p.primary };
    return .{ .list = list, .made = docs.made, .places = places };
}

/// `d` as data in `arena`; its path and the text's bytes are its own.
pub fn takeDocument(arena: Allocator, d: *const documents.Document) Allocator.Error!Document {
    return .{
        .path = d.path,
        .id = d.id,
        .text = try .take(arena, &d.buf),
        .opened = try text.Saved.takeSnapshot(arena, &d.opened),
        .saved = if (d.saved) |*s| try text.Saved.takeSnapshot(arena, s) else null,
        .saves = d.saves,
        .stamp = d.stamp,
        .unfinished = d.unfinished,
        .indent = d.indent,
    };
}

/// Opens the documents of `saved` in `docs`, which has none. Returns the
/// paths of those that could not be made, in `arena`.
pub fn makeDocuments(arena: Allocator, saved: *const Documents, docs: *documents.Documents) Allocator.Error![]const []const u8 {
    var lost: std.ArrayList([]const u8) = .empty;
    for (saved.list) |*s| {
        makeDocument(s, docs) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.BadSaved => try lost.append(arena, s.path),
        };
    }
    docs.made = @max(docs.made, saved.made);
    for (saved.places) |p| try docs.addPlace(p.path, p.selections, p.primary);
    return lost.items;
}

/// Opens the document `s` in `docs`, which has none of its path.
pub fn makeDocument(s: *const Document, docs: *documents.Documents) text.Saved.Error!void {
    const gpa = docs.gpa;
    if (docs.find(s.path) != null) return error.BadSaved;
    var opened: text.Snapshot, var saved: ?text.Snapshot, const buf = made: {
        var buf = try s.text.make(gpa);
        errdefer buf.deinit();
        var opened = try text.Saved.makeSnapshot(gpa, &buf, s.opened);
        errdefer opened.deinit(gpa);
        break :made .{ opened, if (s.saved) |p| try text.Saved.makeSnapshot(gpa, &buf, p) else null, buf };
    };
    const d = docs.adoptBuffer(s.path, buf) catch |err| {
        opened.deinit(gpa);
        if (saved) |*x| x.deinit(gpa);
        return err;
    };
    d.opened.deinit(gpa);
    d.opened = opened;
    d.saved = saved;
    d.id = s.id;
    d.saves = s.saves;
    d.stamp = s.stamp;
    d.unfinished = s.unfinished;
    d.indent = s.indent;
    // later ones never get this one's
    docs.made = @max(docs.made, s.id);
}

/// `designs` as data in `arena`; strings are the designs' own.
pub fn takeDesigns(arena: Allocator, designs: *const designs_mod.Designs) Allocator.Error!Designs {
    var list: std.ArrayList(Design) = .empty;
    for (designs.list.items) |e| {
        const d = e.design() orelse continue;
        const s = try designer.Saved.take(arena, d) orelse continue;
        try list.append(arena, .{ .path = e.path, .design = s });
    }
    return .{ .list = list.items };
}

/// Opens the forms of `saved` in `designs`, which has none, tied to its
/// documents, made before. Returns the paths of those that could not be
/// made, in `arena`: their undo trees are gone, their texts are not.
pub fn makeDesigns(arena: Allocator, saved: *const Designs, designs: *designs_mod.Designs) Allocator.Error![]const []const u8 {
    var lost: std.ArrayList([]const u8) = .empty;
    for (saved.list) |*s| {
        designs.restore(s.path, &s.design) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.BadSaved => try lost.append(arena, s.path),
        };
    }
    return lost.items;
}
