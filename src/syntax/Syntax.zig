//! A buffer's syntax tree in its language, parsed again from the buffer's
//! changes after each edit (tree-sitter's incremental parsing), and what
//! the grammar's queries say of it: the captures of the highlights, the
//! folds and the indentation of a new line.

const std = @import("std");
const ts = @import("tree_sitter");
const text = @import("rstd").text;
const languages = @import("languages.zig");
const Job = @import("Job.zig");
const Query = @import("Query.zig");

const Allocator = std.mem.Allocator;
const Buffer = text.Buffer;
const Language = languages.Language;
const Range = text.Range;
const Syntax = @This();

pub const Tree = ts.TSTree;
pub const Error = error{ParseFailed};
pub const UpdateError = Error || Allocator.Error;

language: Language,
/// The job's while one parses.
parser: *ts.TSParser,
/// The tree the queries read: the last parsed, edited to the text since.
tree: ?*ts.TSTree = null,
/// Texts at least this long are parsed on a thread of their own.
async_min_bytes: u64 = 1 << 20,
/// The parse running on its own thread, if any.
job: ?*Job = null,
/// Counts the trees taken, for what is computed from one.
generation: u64 = 0,

/// Panics if the grammar does not suit the runtime, which the build fixes.
pub fn init(language: Language) Error!Syntax {
    const parser = ts.ts_parser_new() orelse return error.ParseFailed;
    if (!ts.ts_parser_set_language(parser, language.grammar())) std.debug.panic("the {t} grammar does not suit tree-sitter", .{language});
    return .{ .language = language, .parser = parser };
}

/// Waits for a job that parses.
pub fn deinit(self: *Syntax) void {
    if (self.job) |job| if (job.finish()) |t| ts.ts_tree_delete(t);
    if (self.tree) |t| ts.ts_tree_delete(t);
    ts.ts_parser_delete(self.parser);
}

/// Whether a parse runs on its own thread: the tree is behind the text
/// until a later `update` takes the parse's.
pub fn parsing(self: *const Syntax) bool {
    return self.job != null;
}

fn point(p: text.Point) ts.TSPoint {
    return .{ .row = @intCast(p.row), .column = @intCast(p.column) };
}

/// tree-sitter's reader of the buffer: the rest of the piece at `byte`.
fn read(payload: ?*anyopaque, byte: u32, _: ts.TSPoint, bytes_read: [*c]u32) callconv(.c) [*c]const u8 {
    const buf: *const Buffer = @ptrCast(@alignCast(payload));
    const chunk = buf.chunkAt(byte);
    bytes_read.* = @intCast(chunk.len);
    return chunk.ptr;
}

/// Brings the tree up to `buf`'s text: its changes, which this clears,
/// are given to the old tree, and the text parsed again from it; the first
/// time, parsed whole. `buf` keeps its changes (`track_changes`). A text
/// of `async_min_bytes` or more is parsed on a thread of its own, from a
/// copy: meanwhile the tree is the last one, edited to the text, and the
/// first `update` after the parse ends takes its tree, given the edits
/// made since, and parses again if there were any.
pub fn update(self: *Syntax, buf: *Buffer) UpdateError!void {
    if (self.job) |job| {
        try job.since.ensureUnusedCapacity(job.gpa, buf.changes.items.len);
        for (buf.changes.items) |c| {
            const e = edit(c);
            if (self.tree) |t| ts.ts_tree_edit(t, &e);
            job.since.appendAssumeCapacity(e);
        }
        buf.changes.clearRetainingCapacity();
        if (!job.finished()) return;
        self.job = null;
        const again = job.since.items.len != 0;
        self.take(job.finish() orelse return error.ParseFailed);
        // the new tree has the edits; the text since is parsed again
        if (again) try self.start(buf);
        return;
    }
    if (self.tree != null and buf.changes.items.len == 0) return;
    if (self.tree) |t| for (buf.changes.items) |c| {
        const e = edit(c);
        ts.ts_tree_edit(t, &e);
    };
    buf.changes.clearRetainingCapacity();
    if (buf.len() >= self.async_min_bytes) return self.start(buf);
    try self.parseHere(buf);
}

fn edit(c: text.Change) ts.TSInputEdit {
    return .{
        .start_byte = @intCast(c.start),
        .old_end_byte = @intCast(c.old_end),
        .new_end_byte = @intCast(c.new_end),
        .start_point = point(c.start_point),
        .old_end_point = point(c.old_end_point),
        .new_end_point = point(c.new_end_point),
    };
}

fn parseHere(self: *Syntax, buf: *Buffer) Error!void {
    const input: ts.TSInput = .{ .payload = buf, .read = read, .encoding = ts.TSInputEncodingUTF8, .decode = null };
    self.take(ts.ts_parser_parse(self.parser, self.tree, input) orelse return error.ParseFailed);
}

fn take(self: *Syntax, new: *ts.TSTree) void {
    if (self.tree) |t| ts.ts_tree_delete(t);
    self.tree = new;
    self.generation +%= 1;
}

/// Starts a job on a copy of `buf`'s text; where no thread can be had,
/// parses here.
fn start(self: *Syntax, buf: *Buffer) UpdateError!void {
    const gpa = buf.gpa;
    const copy = try buf.slice(gpa, .{ .min = 0, .max = buf.len() });
    const old = if (self.tree) |t| ts.ts_tree_copy(t) else null;
    self.job = Job.start(gpa, self.parser, old, copy) catch |err| {
        if (old) |t| ts.ts_tree_delete(t);
        gpa.free(copy);
        switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return self.parseHere(buf),
        }
    };
}

/// A node's bytes captured by a query, with the capture's ID.
pub const Capture = struct {
    range: Range,
    id: u32,
    node: ts.TSNode,

    /// The grammar's name of the node's kind.
    pub fn nodeType(self: Capture) []const u8 {
        return std.mem.span(ts.ts_node_type(self.node));
    }

    /// Whether a node around this one, `levels` up at most, is of `kind`.
    pub fn isIn(self: Capture, kind: []const u8, levels: u8) bool {
        var n = self.node;
        for (0..levels) |_| {
            n = ts.ts_node_parent(n);
            if (ts.ts_node_is_null(n)) return false;
            if (std.mem.eql(u8, std.mem.span(ts.ts_node_type(n)), kind)) return true;
        }
        return false;
    }
};

/// The captures of `query` in `range` that meet its predicates, in the
/// order tree-sitter gives them (by start, then by pattern), in `arena`.
pub fn captures(self: *const Syntax, arena: Allocator, buf: *const Buffer, query: *const Query, range: Range) Allocator.Error![]Capture {
    return capturesIn(self.tree orelse return &.{}, arena, buf, query, range);
}

/// As `captures`, of `tree`, which is of `buf`'s text.
pub fn capturesIn(tree: *const ts.TSTree, arena: Allocator, buf: *const Buffer, query: *const Query, range: Range) Allocator.Error![]Capture {
    const cursor = ts.ts_query_cursor_new() orelse return error.OutOfMemory;
    defer ts.ts_query_cursor_delete(cursor);
    _ = ts.ts_query_cursor_set_byte_range(cursor, @intCast(range.min), @intCast(range.max));
    ts.ts_query_cursor_exec(cursor, query.query, ts.ts_tree_root_node(tree));
    var out: std.ArrayList(Capture) = .empty;
    var m: ts.TSQueryMatch = undefined;
    var index: u32 = 0;
    while (ts.ts_query_cursor_next_capture(cursor, &m, &index)) {
        if (!try query.accepts(arena, buf, &m)) continue;
        const c = m.captures[index];
        try out.append(arena, .{ .range = .{ .min = ts.ts_node_start_byte(c.node), .max = ts.ts_node_end_byte(c.node) }, .id = c.index, .node = c.node });
    }
    return out.items;
}

/// Rows a fold hides: those after `row` up to `last`.
pub const Fold = struct { row: u64, last: u64 };

/// A heading: its fold goes on to the next one in `scope` of its level or
/// a lower one.
const Heading = struct { min: u64, last_row: u64, level: u8, scope: Range };

/// The folds of `query` of two lines or more, sorted by row, the outer
/// first; one per starting row: its `@fold` captures, and its headings
/// with something under them, `@fold.1` and so on by their level. Blank
/// lines at a fold's end stay in view.
pub fn folds(self: *const Syntax, arena: Allocator, buf: *const Buffer, query: *const Query) Allocator.Error![]Fold {
    const all = try self.captures(arena, buf, query, .{ .min = 0, .max = buf.len() });
    var out: std.ArrayList(Fold) = .empty;
    var headings: std.ArrayList(Heading) = .empty;
    for (all) |c| {
        const name = query.captureName(c.id);
        if (std.mem.eql(u8, name, "fold")) {
            try addFold(arena, buf, &out, c.range, 0);
        } else if (std.mem.cutPrefix(u8, name, "fold.")) |level| {
            try headings.append(arena, .{ .min = c.range.min, .last_row = headingEnd(buf, c.node), .level = std.fmt.parseInt(u8, level, 10) catch continue, .scope = scopeOf(c.node) });
        }
    }
    for (headings.items, 1..) |h, i| {
        const end = for (headings.items[i..]) |next| {
            if (next.min >= h.scope.max) break h.scope.max;
            if (next.level <= h.level and std.meta.eql(next.scope, h.scope)) break next.min;
        } else h.scope.max;
        try addFold(arena, buf, &out, .{ .min = h.min, .max = end }, h.last_row - buf.lineOf(h.min));
    }
    std.sort.pdq(Fold, out.items, {}, struct {
        fn lessThan(_: void, a: Fold, b: Fold) bool {
            return a.row < b.row or (a.row == b.row and a.last > b.last);
        }
    }.lessThan);
    var n: usize = 0;
    for (out.items) |f| {
        if (n != 0 and out.items[n - 1].row == f.row) continue;
        out.items[n] = f;
        n += 1;
    }
    return out.items[0..n];
}

/// Appends the fold of `range`, if it has more than `own` rows after its
/// first.
fn addFold(arena: Allocator, buf: *const Buffer, out: *std.ArrayList(Fold), range: Range, own: u64) Allocator.Error!void {
    const row = buf.lineOf(range.min);
    var last = lastRow(buf, range);
    while (last > row and std.mem.trim(u8, try buf.slice(arena, buf.lineRange(last)), " \t\r\n").len == 0) last -= 1;
    if (last > row + own) try out.append(arena, .{ .row = row, .last = last });
}

/// The last row of `range`; one ending at a line's start ends on the line
/// before.
fn lastRow(buf: *const Buffer, range: Range) u64 {
    return buf.lineOf(if (range.max > range.min) range.max - 1 else range.max);
}

/// The last row of the heading `node` itself: in a quote, the node goes on
/// over the next line's mark.
fn headingEnd(buf: *const Buffer, node: ts.TSNode) u64 {
    var i = ts.ts_node_child_count(node);
    while (i > 0) {
        i -= 1;
        const c = ts.ts_node_child(node, i);
        if (!std.mem.eql(u8, std.mem.span(ts.ts_node_type(c)), "block_continuation")) return buf.lineOf(ts.ts_node_start_byte(c));
    }
    return buf.lineOf(ts.ts_node_start_byte(node));
}

/// What holds the heading `node`: the text, or a quote or a list's item,
/// past the sections the Markdown grammar puts around headings.
fn scopeOf(node: ts.TSNode) Range {
    var n = ts.ts_node_parent(node);
    while (std.mem.eql(u8, std.mem.span(ts.ts_node_type(n)), "section")) n = ts.ts_node_parent(n);
    return .{ .min = ts.ts_node_start_byte(n), .max = ts.ts_node_end_byte(n) };
}

/// The indentation of a new line begun at `at`, from `query` (its
/// `@indent.begin` captures): the innermost such node that holds `at`
/// adds `unit` to its first line's indentation. Null where none does.
pub fn indentAt(self: *const Syntax, arena: Allocator, buf: *const Buffer, query: *const Query, at: u64, unit: []const u8) Allocator.Error!?[]const u8 {
    const all = try self.captures(arena, buf, query, .{ .min = at, .max = at + 1 });
    var inner: ?Range = null;
    for (all) |c| {
        if (!std.mem.eql(u8, query.captureName(c.id), "indent.begin")) continue;
        if (!(c.range.min < at and at < c.range.max)) continue;
        if (inner) |r| if (c.range.min < r.min) continue;
        inner = c.range;
    }
    const node = inner orelse return null;
    const line = buf.lineRange(buf.lineOf(node.min));
    const head = try buf.slice(arena, line);
    var n: usize = 0;
    while (n < head.len and (head[n] == ' ' or head[n] == '\t')) n += 1;
    return try std.mem.concat(arena, u8, &.{ head[0..n], unit });
}
