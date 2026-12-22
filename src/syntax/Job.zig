//! A parse on a thread of its own: of a copy of the text, from a copy of
//! the old tree (tree-sitter's way to use a tree on two threads), by a
//! parser nothing else uses until the job is finished. The thread touches
//! `parser`, `old`, `text`, `result` and `done` alone, and the thread that
//! started the job the rest; that one reads the result only after joining
//! the thread.

const std = @import("std");
const ts = @import("tree_sitter");

const Allocator = std.mem.Allocator;

const Job = @This();

gpa: Allocator,
parser: *ts.TSParser,
/// A copy of the old tree, edited to the text.
old: ?*ts.TSTree,
/// The text to parse.
text: []u8,
result: ?*ts.TSTree = null,
done: std.atomic.Value(bool) = .init(false),
thread: std.Thread = undefined,
/// The starting thread's: the edits made to the text since the copy, for
/// the job's tree.
since: std.ArrayList(ts.TSInputEdit) = .empty,

/// Starts parsing `text` with `parser` from `old`; the job takes both,
/// and has the parser to itself until `finish`. On an error they stay the
/// caller's.
pub fn start(gpa: Allocator, parser: *ts.TSParser, old: ?*ts.TSTree, text: []u8) (Allocator.Error || std.Thread.SpawnError)!*Job {
    const self = try gpa.create(Job);
    errdefer gpa.destroy(self);
    self.* = .{ .gpa = gpa, .parser = parser, .old = old, .text = text };
    self.thread = try std.Thread.spawn(.{}, run, .{self});
    return self;
}

fn run(self: *Job) void {
    self.result = ts.ts_parser_parse_string(self.parser, self.old, self.text.ptr, @intCast(self.text.len));
    self.done.store(true, .release);
}

/// Whether the parse is over, so that `finish` does not wait.
pub fn finished(self: *const Job) bool {
    return self.done.load(.acquire);
}

/// Waits for the parse, frees the job and gives its tree with the edits
/// made since; null when the parse failed.
pub fn finish(self: *Job) ?*ts.TSTree {
    self.thread.join();
    const tree = self.result;
    if (tree) |t| for (self.since.items) |*e| ts.ts_tree_edit(t, e);
    if (self.old) |t| ts.ts_tree_delete(t);
    const gpa = self.gpa;
    self.since.deinit(gpa);
    gpa.free(self.text);
    gpa.destroy(self);
    return tree;
}
