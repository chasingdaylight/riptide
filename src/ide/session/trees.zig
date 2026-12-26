//! The undo trees in a session's file (#772; `docs/design.md`, "Reopening
//! as it was left"): a part for each document that has steps, and one for
//! each form open in the designer, whose steps are of its files' trees. A
//! tree is taken only where it gives the text kept beside it; without it
//! the text is one step over its file.

const std = @import("std");
const documents = @import("../documents.zig");
const file = @import("file.zig");
const form_files = @import("../../code/files.zig");
const saved_texts = @import("../saved/texts.zig");
const written = @import("../saved/written.zig");
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;
const Document = documents.Document;
const Part = file.Part;

/// How many bytes the documents of one session may have in all with their
/// trees; those past it go without. A text not saved has no limit.
pub const max_bytes = 16 << 20;

const text_prefix = "undo ";
const form_prefix = "designer ";

pub const Trees = struct {
    /// Written as parts by `add`, on the thread that writes the file.
    documents: []const saved_texts.Document = &.{},
    designs: []const Part = &.{},
};

/// The trees of `fr`, all of it `arena`'s own. A form is taken with all its
/// files or not at all.
pub fn take(arena: Allocator, fr: *Frame, limit: u64) Allocator.Error!Trees {
    var list: std.ArrayList(saved_texts.Document) = .empty;
    var left = limit;
    for (fr.documents.list.items) |d| {
        const steps = d.buf.history.groups.items.len;
        if (steps == 0 and !fr.designs.uses(&d.buf)) continue;
        const size = d.buf.original.len + d.buf.added.items.len + steps * @sizeOf(@TypeOf(d.buf.history.groups.items[0]));
        if (size > left) continue;
        left -= size;
        var one = try saved_texts.takeDocument(arena, d);
        one.path = try absolute(fr, arena, d.path);
        one.text.original = try arena.dupe(u8, one.text.original);
        one.text.added = try arena.dupe(u8, one.text.added);
        try list.append(arena, one);
    }
    var forms: std.ArrayList(Part) = .empty;
    const designs = try saved_texts.takeDesigns(arena, &fr.designs);
    for (designs.list) |from| {
        var s = from;
        s.path = try absolute(fr, arena, s.path);
        s.design.file = try absolute(fr, arena, s.design.file);
        const paths = try filesOf(arena, &s) orelse continue;
        for (paths) |p| {
            if (p.len != 0 and !has(list.items, p)) break;
        } else try forms.append(arena, .{ .name = try std.mem.concat(arena, u8, &.{ form_prefix, s.path }), .bytes = try written.write(arena, s) });
    }
    return .{ .documents = list.items, .designs = forms.items };
}

fn has(list: []const saved_texts.Document, path: []const u8) bool {
    for (list) |*d| if (std.mem.eql(u8, d.path, path)) return true;
    return false;
}

/// `parts` and the trees' after them, in `arena`.
pub fn add(arena: Allocator, parts: []const Part, trees: *const Trees) Allocator.Error![]const Part {
    var out: std.ArrayList(Part) = .empty;
    try out.appendSlice(arena, parts);
    for (trees.documents) |d| try out.append(arena, .{ .name = try std.mem.concat(arena, u8, &.{ text_prefix, d.path }), .bytes = try written.write(arena, d) });
    try out.appendSlice(arena, trees.designs);
    return out.items;
}

/// `path` as another run finds it, whose working folder may be another.
pub fn absolute(fr: *Frame, arena: Allocator, path: []const u8) Allocator.Error![]const u8 {
    const io = fr.io orelse return arena.dupe(u8, path);
    if (path.len == 0) return "";
    return arena.dupe(u8, try fr.projects.absolute(arena, io, path));
}

fn filesOf(arena: Allocator, s: *const saved_texts.Design) Allocator.Error!?[2][]const u8 {
    const where = form_files.paths(arena, s.design.file) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.NotAFormFile => return null,
    };
    return where.paths;
}

/// Makes the documents of a file's `parts` with their trees.
pub const Maker = struct {
    arena: Allocator,
    fr: *Frame,
    parts: []const Part,
    /// The names of the trees that could not be taken.
    lost: *std.ArrayList([]const u8),
    made: std.ArrayList(*Document) = .empty,

    /// The document of `path`, which is not open, with its tree; null where
    /// there is none that gives the text `now`.
    pub fn text(self: *Maker, path: []const u8, now: []const u8) Allocator.Error!?*Document {
        for (self.parts) |*p| if (pathIn(p, text_prefix)) |x| if (std.mem.eql(u8, x, path)) {
            const d = try self.make(p, path) orelse return null;
            // a text kept is not its file's
            if (try self.fr.documents.holds(d, now) and (d.buf.isModified() or d.stamp == null)) {
                try self.made.append(self.arena, d);
                return d;
            }
            self.fr.documents.close(d);
            try self.lost.append(self.arena, p.name);
            return null;
        };
        return null;
    }

    /// Makes the documents left, whose texts were their files', and then the
    /// forms. A file written meanwhile is read as one more step. Returns the
    /// paths of those with changes not saved all the same: the text kept
    /// beside the tree could not be read.
    pub fn rest(self: *Maker) Allocator.Error![]const []const u8 {
        const docs = &self.fr.documents;
        const io = self.fr.io orelse return &.{};
        var changed: std.ArrayList([]const u8) = .empty;
        var as_files: std.ArrayList(*Document) = .empty;
        for (self.parts) |*p| if (pathIn(p, text_prefix)) |path| {
            if (docs.find(path) != null) continue;
            const d = try self.make(p, path) orelse continue;
            if (d.buf.isModified()) {
                try changed.append(self.arena, path);
            } else if (documents.Stamp.of(io, path) == null) {
                // the file is gone, which its tab says
                docs.close(d);
                continue;
            } else try as_files.append(self.arena, d);
            try self.made.append(self.arena, d);
        };
        for (self.parts) |*p| if (pathIn(p, form_prefix) != null) try self.form(p);
        for (as_files.items) |d| {
            if (docs.sameOnDisk(io, d)) {
                docs.keep(io, d);
            } else docs.reload(io, d) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => self.fr.setStatus("A file that changed on disk could not be read again."),
            };
        }
        return changed.items;
    }

    fn make(self: *Maker, p: *const Part, path: []const u8) Allocator.Error!?*Document {
        const docs = &self.fr.documents;
        var s = try self.read(saved_texts.Document, p) orelse return null;
        // the IDs of this run
        s.path = path;
        s.id = docs.made + 1;
        saved_texts.makeDocument(&s, docs) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.BadSaved => {
                try self.lost.append(self.arena, p.name);
                return null;
            },
        };
        const d = docs.find(path) orelse return null;
        d.buf.closeStep();
        return d;
    }

    /// Opens a form in the designer with its tree, if its files have theirs.
    fn form(self: *Maker, p: *const Part) Allocator.Error!void {
        const s = try self.read(saved_texts.Design, p) orelse return;
        const paths = try filesOf(self.arena, &s) orelse return self.lost.append(self.arena, p.name);
        for (paths) |path| if (path.len != 0) {
            const d = self.fr.documents.find(path) orelse return;
            if (std.mem.findScalar(*Document, self.made.items, d) == null) return;
        };
        self.fr.designs.restore(s.path, &s.design) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.BadSaved => try self.lost.append(self.arena, p.name),
        };
    }

    fn read(self: *Maker, comptime T: type, p: *const Part) Allocator.Error!?T {
        return written.read(T, self.arena, try self.arena.dupeSentinel(u8, p.bytes, 0)) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Unreadable => {
                try self.lost.append(self.arena, p.name);
                return null;
            },
        };
    }
};

/// The path a tree's part is of; null for another part.
fn pathIn(p: *const Part, prefix: []const u8) ?[]const u8 {
    if (p.kind != .part or !std.mem.startsWith(u8, p.name, prefix)) return null;
    return p.name[prefix.len..];
}
