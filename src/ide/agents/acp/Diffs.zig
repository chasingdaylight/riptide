//! The diffs of an agent's tool calls (#467), as the Git Diff tab's
//! lines with three lines of context, as a proposed edit's (#465): each
//! made once and kept while its texts stay the same, with what the user
//! chose for each hunk (#525).

const std = @import("std");
const rstd = @import("rstd");
const project = @import("../../../project/__root__.zig");
const Proposals = @import("../Proposals.zig");

const Allocator = std.mem.Allocator;
const Line = project.git.diff.Line;
const Id = rstd.lsp.jsonrpc.Id;
const types = rstd.acp.types;
const Diffs = @This();

const Entry = struct {
    arena: std.heap.ArenaAllocator,
    tool: []const u8,
    index: usize,
    key: u64,
    lines: []const Line,
    /// Each hunk's choice, for the permission request `ask`.
    hunks: []Proposals.Choice = &.{},
    ask: u64 = 0,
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
    var n: usize = 0;
    for (e.lines) |l| n += @intFromBool(l.kind == .hunk);
    e.hunks = try a.alloc(Proposals.Choice, n);
    @memset(e.hunks, .open);
    return e.lines;
}

/// What is chosen for the hunks of the diff `d`, content `index` of the
/// tool call `tool`, to change: all open at first for each permission
/// request `ask`. Without one, as they were left.
pub fn choices(self: *Diffs, tool: []const u8, index: usize, d: types.Diff, ask: ?Id) Allocator.Error![]Proposals.Choice {
    _ = try self.get(tool, index, d);
    for (self.list.items) |*e| if (e.index == index and std.mem.eql(u8, e.tool, tool)) {
        if (ask) |id| {
            const key = askKey(id);
            if (e.ask != key) @memset(e.hunks, .open);
            e.ask = key;
        }
        return e.hunks;
    };
    return &.{};
}

/// Has the choices for content `index` of `tool` be for the permission
/// request whose key is `ask` (#787).
pub fn setAsk(self: *Diffs, tool: []const u8, index: usize, ask: u64) void {
    for (self.list.items) |*e| {
        if (e.index == index and std.mem.eql(u8, e.tool, tool)) e.ask = ask;
    }
}

fn askKey(id: Id) u64 {
    return switch (id) {
        .number => |n| std.hash.Wyhash.hash(1, std.mem.asBytes(&n)),
        .string => |s| std.hash.Wyhash.hash(2, s),
    };
}

test {
    _ = @import("_test/Diffs.zig");
}
