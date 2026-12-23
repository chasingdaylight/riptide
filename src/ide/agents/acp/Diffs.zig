//! The diffs of an agent's tool calls (#467), as the Git Diff tab's
//! lines with three lines of context, as a proposed edit's (#465): each
//! made once and kept while its texts stay the same.

const std = @import("std");
const rstd = @import("rstd");
const project = @import("../../../project/__root__.zig");
const Proposals = @import("../Proposals.zig");

const Allocator = std.mem.Allocator;
const Line = project.git.diff.Line;
const types = rstd.acp.types;
const Diffs = @This();

const Entry = struct {
    arena: std.heap.ArenaAllocator,
    tool: []const u8,
    index: usize,
    key: u64,
    lines: []const Line,
};

gpa: Allocator,
list: std.ArrayList(Entry) = .empty,

pub fn init(gpa: Allocator) Diffs {
    return .{ .gpa = gpa };
}

pub fn deinit(self: *Diffs) void {
    for (self.list.items) |*e| e.arena.deinit();
    self.list.deinit(self.gpa);
}

fn keyOf(d: types.Diff) u64 {
    var h: std.hash.Wyhash = .init(0);
    h.update(d.path);
    h.update(&.{@intFromBool(d.old_text != null)});
    h.update(d.old_text orelse "");
    h.update(&.{0});
    h.update(d.new_text);
    return h.final();
}

/// The lines of the diff `d`, content `index` of the tool call `tool`;
/// valid until the next call for that content.
pub fn get(self: *Diffs, tool: []const u8, index: usize, d: types.Diff) Allocator.Error![]const Line {
    const key = keyOf(d);
    for (self.list.items) |*e| if (e.index == index and std.mem.eql(u8, e.tool, tool)) {
        if (e.key == key) return e.lines;
        _ = e.arena.reset(.retain_capacity);
        return fill(e, tool, index, key, d);
    };
    try self.list.append(self.gpa, .{ .arena = .init(self.gpa), .tool = "", .index = index, .key = key, .lines = &.{} });
    return fill(&self.list.items[self.list.items.len - 1], tool, index, key, d);
}

fn fill(e: *Entry, tool: []const u8, index: usize, key: u64, d: types.Diff) Allocator.Error![]const Line {
    const a = e.arena.allocator();
    e.tool = try a.dupe(u8, tool);
    e.index = index;
    e.key = key;
    e.lines = try project.git.diff.parse(a, try rstd.text.diff.unified(a, d.old_text orelse "", d.new_text, Proposals.context));
    return e.lines;
}

test {
    _ = @import("_test/Diffs.zig");
}
