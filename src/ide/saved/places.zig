//! What refers to a document's text as plain data (#787): the texts the
//! problems are about (`problem_texts.zig`), the results of the analysis,
//! and the debugger's lines on their text (`debugger/text_lines.zig`). A
//! text is the pieces of its document's buffer, which is made before, with
//! its ID and its sources as they were (`texts.zig`); one whose document
//! is closed is of no use, and is left out.

const std = @import("std");
const text = @import("rstd").text;
const analysis_mod = @import("../analysis.zig");
const documents = @import("../documents.zig");
const own = @import("own.zig").own;
const problem_texts = @import("../problem_texts.zig");
const project_mod = @import("../../project/__root__.zig");
const text_lines = @import("../debugger/text_lines.zig");
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;
const Breakpoint = project_mod.debugging.Breakpoint;
const Error = text.Saved.Error;
const Piece = text.Saved.Piece;
const Problem = project_mod.problems.Problem;

/// `problem_texts.Texts`' entry.
pub const Text = struct { doc: u64 = 0, path: []const u8 = "", pieces: []const Piece = &.{} };

/// `analysis.Result`.
pub const Result = struct {
    kind: analysis_mod.Kind = .ast,
    path: []const u8 = "",
    version: u64 = 0,
    problems: []const Problem = &.{},
    texts: []const Text = &.{},
};

/// `analysis.Seen`; when it changed is not kept, so that what waited to be
/// checked is checked at once.
pub const Seen = struct { path: []const u8 = "", version: u64 = 0, saves: u64 = 0 };

/// `analysis.Analysis`. A check that runs is run again.
pub const Analysis = struct {
    root: []const u8 = "",
    results: []const Result = &.{},
    seen: []const Seen = &.{},
    build_wanted: bool = false,
    tidy_wanted: []const []const u8 = &.{},
    told: bool = false,

    fn take(arena: Allocator, docs: *const documents.Documents, a: *const analysis_mod.Analysis) Allocator.Error!Analysis {
        const results = try arena.alloc(Result, a.results.items.len);
        for (results, a.results.items) |*to, *r| to.* = .{ .kind = r.kind, .path = r.path, .version = r.version, .problems = r.problems, .texts = try takeTexts(arena, docs, &r.texts) };
        const seen = try arena.alloc(Seen, a.seen.items.len);
        for (seen, a.seen.items) |*to, s| to.* = .{ .path = s.path, .version = s.version, .saves = s.saves };
        var tidy: std.ArrayList([]const u8) = .empty;
        if (a.jobs.get(.tidy)) |j| try tidy.append(arena, j.path);
        for (a.tidy_wanted.items) |p| try tidy.append(arena, p);
        return .{ .root = a.root, .results = results, .seen = seen, .build_wanted = a.build_wanted or a.jobs.get(.build) != null, .tidy_wanted = tidy.items, .told = a.told };
    }

    fn put(self: *const Analysis, docs: *documents.Documents, a: *analysis_mod.Analysis) Error!void {
        const gpa = a.gpa;
        a.root = try gpa.dupe(u8, self.root);
        try a.results.ensureUnusedCapacity(gpa, self.results.len);
        for (self.results) |*r| {
            var arena: std.heap.ArenaAllocator = .init(gpa);
            errdefer arena.deinit();
            const found = try own(arena.allocator(), r.problems);
            const path = try own(arena.allocator(), r.path);
            const texts = try makeTexts(gpa, docs, r.texts);
            a.results.appendAssumeCapacity(.{ .arena = arena, .kind = r.kind, .path = path, .version = r.version, .problems = found, .texts = texts });
        }
        try a.seen.ensureUnusedCapacity(gpa, self.seen.len);
        for (self.seen) |s| a.seen.appendAssumeCapacity(.{ .path = try gpa.dupe(u8, s.path), .version = s.version, .saves = s.saves, .changed_us = 0 });
        try a.tidy_wanted.ensureUnusedCapacity(gpa, self.tidy_wanted.len);
        for (self.tidy_wanted) |p| a.tidy_wanted.appendAssumeCapacity(try gpa.dupe(u8, p));
        a.build_wanted = self.build_wanted;
        a.told = self.told;
        a.version += 1;
    }
};

/// What a breakpoint of the project's settings is now that their text does
/// not say.
pub const At = struct { line: u32 = 0, file_line: u32 = 0, anchor: u32 = 0, hit_count: u64 = 0, bound: project_mod.debugging.Bound = .unknown };

/// `text_lines.Anchor`.
pub const Anchor = struct { id: u32 = 0, doc: u64 = 0, pieces: []const Piece = &.{}, offset: u64 = 0, saves: u64 = 0 };

/// `text_lines.Lines`.
pub const Lines = struct {
    anchors: []const Anchor = &.{},
    made: u32 = 0,
    built: []const Text = &.{},
    for_build: bool = false,

    fn take(arena: Allocator, docs: *const documents.Documents, l: *const text_lines.Lines) Allocator.Error!Lines {
        var anchors: std.ArrayList(Anchor) = .empty;
        for (l.anchors.items) |*x| {
            if (docOf(docs, x.doc) == null) continue;
            try anchors.append(arena, .{ .id = x.id, .doc = x.doc, .pieces = try text.Saved.takeSnapshot(arena, &x.text), .offset = x.offset, .saves = x.saves });
        }
        return .{ .anchors = anchors.items, .made = l.made, .built = try takeTexts(arena, docs, &l.built), .for_build = l.for_build };
    }

    fn put(self: *const Lines, docs: *documents.Documents, l: *text_lines.Lines) Error!void {
        try l.anchors.ensureUnusedCapacity(l.gpa, self.anchors.len);
        for (self.anchors) |x| {
            const d = docOf(docs, x.doc) orelse continue;
            const snap = try text.Saved.makeSnapshot(l.gpa, &d.buf, x.pieces);
            l.anchors.appendAssumeCapacity(.{ .id = x.id, .doc = x.doc, .text = snap, .offset = @min(x.offset, snap.len), .saves = x.saves });
        }
        l.made = self.made;
        l.built = try makeTexts(l.gpa, docs, self.built);
        l.for_build = self.for_build;
    }
};

/// The texts the last build read.
build: []const Text = &.{},
analysis: Analysis = .{},
lines: Lines = .{},
/// Of each breakpoint of the project, in their order.
breakpoints: []const At = &.{},

const Places = @This();

/// `fr`'s data in `arena`; strings are the frame's own.
pub fn take(arena: Allocator, fr: *const Frame) Allocator.Error!Places {
    const list: []const Breakpoint = if (fr.projects.current) |*p| p.settings.debugging.breakpoints.items else &.{};
    const at = try arena.alloc(At, list.len);
    for (at, list) |*to, b| to.* = .{ .line = b.line, .file_line = b.file_line, .anchor = b.anchor, .hit_count = b.hit_count, .bound = b.bound };
    return .{
        .build = try takeTexts(arena, &fr.documents, &fr.problem_list.build_texts),
        .analysis = try .take(arena, &fr.documents, &fr.analysis),
        .lines = try .take(arena, &fr.documents, &fr.debugger.lines),
        .breakpoints = at,
    };
}

/// Fills `fr`, a new frame with the documents and the project already made.
pub fn put(self: *const Places, fr: *Frame) Error!void {
    const docs = &fr.documents;
    fr.problem_list.build_texts = try makeTexts(fr.problem_list.arena.child_allocator, docs, self.build);
    try self.analysis.put(docs, &fr.analysis);
    try self.lines.put(docs, &fr.debugger.lines);
    const p = if (fr.projects.current) |*p| p else return;
    // the texts are the build's that ran last, not to be taken again
    fr.problem_list.key.runs = p.build.runs;
    const list = p.settings.debugging.breakpoints.items;
    if (list.len != self.breakpoints.len) return error.BadSaved;
    for (list, self.breakpoints) |*b, at| {
        b.line = at.line;
        b.file_line = at.file_line;
        b.anchor = at.anchor;
        b.hit_count = at.hit_count;
        b.bound = at.bound;
    }
}

fn docOf(docs: *const documents.Documents, id: u64) ?*documents.Document {
    for (docs.list.items) |d| if (d.id == id) return d;
    return null;
}

fn takeTexts(arena: Allocator, docs: *const documents.Documents, texts: *const problem_texts.Texts) Allocator.Error![]const Text {
    var out: std.ArrayList(Text) = .empty;
    for (texts.list.items) |*e| {
        if (docOf(docs, e.id) == null) continue;
        try out.append(arena, .{ .doc = e.id, .path = e.path, .pieces = try text.Saved.takeSnapshot(arena, &e.text) });
    }
    return out.items;
}

fn makeTexts(gpa: Allocator, docs: *documents.Documents, list: []const Text) Error!problem_texts.Texts {
    var out: problem_texts.Texts = .{};
    errdefer out.deinit(gpa);
    try out.list.ensureUnusedCapacity(gpa, list.len);
    for (list) |t| {
        const d = docOf(docs, t.doc) orelse continue;
        var snap = try text.Saved.makeSnapshot(gpa, &d.buf, t.pieces);
        errdefer snap.deinit(gpa);
        out.list.appendAssumeCapacity(.{ .id = t.doc, .path = try gpa.dupe(u8, t.path), .text = snap });
    }
    return out;
}
