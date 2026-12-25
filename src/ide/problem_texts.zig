//! The texts that problems are about, for the problems to stay on their
//! text as it is edited: a compiler reports the lines of the files as they
//! were saved when it read them, and `zig ast-check` those of the text it
//! was given. Each open file's text is kept as its buffer's pieces
//! (`text.Snapshot`), by which a place in it is found in the text now. The
//! language servers' problems move with the texts the servers are given
//! (`lsp/diagnostics.zig`).

const std = @import("std");
const text = @import("rstd").text;
const documents = @import("documents.zig");
const project_mod = @import("../project/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Document = documents.Document;
const Problem = project_mod.problems.Problem;
const samePath = project_mod.CompileCommands.samePath;

/// The texts of the files open, as they were read.
pub const Texts = struct {
    list: std.ArrayList(Entry) = .empty,

    const Entry = struct {
        /// The document's (`Document.id`).
        id: u64,
        /// Absolute.
        path: []const u8,
        text: text.Snapshot,
    };

    pub fn deinit(self: *Texts, gpa: Allocator) void {
        self.clear(gpa);
        self.list.deinit(gpa);
    }

    pub fn clear(self: *Texts, gpa: Allocator) void {
        for (self.list.items) |*e| free(gpa, e);
        self.list.clearRetainingCapacity();
    }

    fn free(gpa: Allocator, e: *Entry) void {
        gpa.free(e.path);
        e.text.deinit(gpa);
    }

    /// Adds the files open that are not among them, as they are saved. One
    /// opened after its problems were found is as it was then, unless it
    /// was saved and closed in between.
    pub fn addOpen(self: *Texts, gpa: Allocator, fr: *Frame) Allocator.Error!void {
        for (fr.documents.list.items) |d| {
            const known = for (self.list.items) |e| {
                if (e.id == d.id) break true;
            } else false;
            if (known) continue;
            const saved = if (d.saved) |*s| s else &d.opened;
            try self.add(gpa, fr, d, try saved.dupe(gpa));
        }
    }

    /// Adds `d`'s text as it is now.
    pub fn addNow(self: *Texts, gpa: Allocator, fr: *Frame, d: *const Document) Allocator.Error!void {
        try self.add(gpa, fr, d, try .take(gpa, &d.buf));
    }

    /// Adds `snap`, which it takes, as `d`'s text.
    fn add(self: *Texts, gpa: Allocator, fr: *Frame, d: *const Document, snap: text.Snapshot) Allocator.Error!void {
        var own = snap;
        errdefer own.deinit(gpa);
        const path = if (fr.io) |io| try fr.projects.absolute(gpa, io, d.path) else d.path;
        const own_path = if (path.ptr == d.path.ptr) try gpa.dupe(u8, path) else path;
        errdefer gpa.free(own_path);
        try self.list.append(gpa, .{ .id = d.id, .path = own_path, .text = own });
    }
};

/// Finds where problems are now; made for one use of the texts as they are.
pub const Follower = struct {
    fr: *Frame,
    arena: Allocator,
    now: std.ArrayList(Now) = .empty,

    const Now = struct { doc: *const Document, text: text.Snapshot };

    pub fn init(fr: *Frame, arena: Allocator) Follower {
        return .{ .fr = fr, .arena = arena };
    }

    /// `p`, which is about a text of `texts`, where its text is now; as it
    /// is where its file is not open.
    pub fn follow(self: *Follower, texts: *const Texts, p: Problem) Allocator.Error!Problem {
        if (p.line == 0 or texts.list.items.len == 0) return p;
        const io = self.fr.io orelse return p;
        const path = try self.fr.projects.absolute(self.arena, io, p.path);
        // the last is the one opened last, if it was closed in between
        var i = texts.list.items.len;
        const e = while (i > 0) {
            i -= 1;
            if (samePath(texts.list.items[i].path, path)) break &texts.list.items[i];
        } else return p;
        const n = try self.nowOf(e.id) orelse return p;
        const buf = &n.doc.buf;
        const row = p.line - 1;
        const was = e.text.offsetOf(buf, .{ .row = row, .column = p.column -| 1 });
        const off = e.text.follow(&n.text, was);
        const at = buf.pointOf(off);
        const end = if (p.end_column == 0) was else e.text.offsetOf(buf, .{ .row = row, .column = p.end_column - 1 });
        // what is typed at its end is not in it
        const off_end = if (end > was) e.text.follow(&n.text, end - 1) + 1 else off;
        if (at.row == row and off == was and off_end == end) return p;
        var out = p;
        out.line = std.math.lossyCast(u32, at.row + 1);
        out.column = std.math.lossyCast(u32, at.column + 1);
        const to = buf.pointOf(off_end);
        out.end_column = if (to.row == at.row and to.column > at.column) std.math.lossyCast(u32, to.column + 1) else 0;
        return out;
    }

    /// The document `id` with its text now, if it is open.
    fn nowOf(self: *Follower, id: u64) Allocator.Error!?*const Now {
        for (self.now.items) |*n| if (n.doc.id == id) return n;
        for (self.fr.documents.list.items) |d| if (d.id == id) {
            try self.now.append(self.arena, .{ .doc = d, .text = try .take(self.arena, &d.buf) });
            return &self.now.items[self.now.items.len - 1];
        };
        return null;
    }
};
