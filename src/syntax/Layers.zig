//! The parts of a text in a language other than its own, each with a syntax
//! tree: a fence's code, and what a Markdown paragraph, heading or table
//! cell has, which its grammar leaves to a second one. Where they are, an
//! injections query says (`@injection.content`, with its language captured
//! as `@injection.language` or set by `#set!`), as tree-sitter's own
//! highlighter takes it. A part is parsed when it is first asked for, from a
//! copy of its text without what belongs to the text around it (a quote's
//! marks), and kept by that text: an edit elsewhere leaves its tree as it
//! is, and one within it has it parsed again.

const std = @import("std");
const ts = @import("tree_sitter");
const text = @import("rstd").text;
const languages = @import("languages.zig");
const Query = @import("Query.zig");

const Allocator = std.mem.Allocator;
const Buffer = text.Buffer;
const Language = languages.Language;
const Range = text.Range;
const Layers = @This();

/// Longer parts are left without a tree; they are parsed as they are drawn.
const max_bytes = 1 << 20;
/// With more than these, the ones the last pass did not ask for go.
const max_kept = 256;

/// A part of a text: its bytes there, and those of them, in order, that are
/// not its own.
pub const Part = struct { language: Language, range: Range, holes: []const Range };

/// A part's tree and the text it is of, counted from the part's start.
pub const Layer = struct { language: Language, holes: []const Range, buf: Buffer, tree: *ts.TSTree, pass: u64 };

gpa: Allocator,
list: std.ArrayList(*Layer) = .empty,
pass: u64 = 0,

pub fn init(gpa: Allocator) Layers {
    return .{ .gpa = gpa };
}

pub fn deinit(self: *Layers) void {
    for (self.list.items) |l| self.destroy(l);
    self.list.deinit(self.gpa);
}

fn destroy(self: *Layers, l: *Layer) void {
    ts.ts_tree_delete(l.tree);
    l.buf.deinit();
    self.gpa.free(l.holes);
    self.gpa.destroy(l);
}

/// Begins a pass over a text; of many layers, those the last pass did not
/// ask for are dropped. The layers given before are not to be used after.
pub fn begin(self: *Layers) void {
    if (self.list.items.len > max_kept) {
        var kept: usize = 0;
        for (self.list.items) |l| {
            if (l.pass != self.pass) {
                self.destroy(l);
                continue;
            }
            self.list.items[kept] = l;
            kept += 1;
        }
        self.list.shrinkRetainingCapacity(kept);
    }
    self.pass += 1;
}

/// The parts that `query`, an injections query, finds in `range` of `buf`,
/// whose tree is `tree`, in languages RIPTIDE has a grammar of; in `arena`.
pub fn find(arena: Allocator, tree: *const ts.TSTree, buf: *const Buffer, query: *const Query, range: Range) Allocator.Error![]Part {
    const cursor = ts.ts_query_cursor_new() orelse return error.OutOfMemory;
    defer ts.ts_query_cursor_delete(cursor);
    _ = ts.ts_query_cursor_set_byte_range(cursor, @intCast(range.min), @intCast(range.max));
    ts.ts_query_cursor_exec(cursor, query.query, ts.ts_tree_root_node(tree));
    var out: std.ArrayList(Part) = .empty;
    var m: ts.TSQueryMatch = undefined;
    while (ts.ts_query_cursor_next_match(cursor, &m)) {
        if (!try query.accepts(arena, buf, &m)) continue;
        var language = if (query.injected[m.pattern_index]) |name| Language.fromName(name) else null;
        var content: ?ts.TSNode = null;
        for (m.captures[0..m.capture_count]) |c| {
            const name = query.captureName(c.index);
            if (std.mem.eql(u8, name, "injection.content")) content = c.node;
            if (std.mem.eql(u8, name, "injection.language")) language = Language.fromName(try buf.slice(arena, rangeOf(c.node)));
        }
        const node = content orelse continue;
        const r = rangeOf(node);
        if (r.max > buf.len() or r.max - r.min > max_bytes) continue;
        // named nodes alone, as Neovim: the block grammar has a paragraph's marks as others
        const holes = try arena.alloc(Range, ts.ts_node_named_child_count(node));
        for (holes, 0..) |*h, i| h.* = rangeOf(ts.ts_node_named_child(node, @intCast(i)));
        try out.append(arena, .{ .language = language orelse continue, .range = r, .holes = holes });
    }
    return out.items;
}

fn rangeOf(n: ts.TSNode) Range {
    return .{ .min = ts.ts_node_start_byte(n), .max = ts.ts_node_end_byte(n) };
}

/// The layer of `part` of `buf`, parsed now where there is none of its
/// text; null where it cannot be parsed. It is good until the next `begin`.
pub fn get(self: *Layers, buf: *const Buffer, part: Part) Allocator.Error!?*const Layer {
    const gpa = self.gpa;
    const own = try buf.slice(gpa, part.range);
    const holes = gpa.alloc(Range, part.holes.len) catch |err| {
        gpa.free(own);
        return err;
    };
    for (holes, part.holes) |*o, h| o.* = .{ .min = h.min - part.range.min, .max = h.max - part.range.min };
    for (self.list.items) |l| {
        if (l.language != part.language or !std.mem.eql(u8, l.buf.original, own) or !sameRanges(l.holes, holes)) continue;
        gpa.free(own);
        gpa.free(holes);
        l.pass = self.pass;
        return l;
    }
    errdefer gpa.free(holes);
    var copy = Buffer.initOwned(gpa, own, own) catch |err| {
        gpa.free(own);
        return err;
    };
    errdefer copy.deinit();
    try self.list.ensureUnusedCapacity(gpa, 1);
    const l = try gpa.create(Layer);
    errdefer gpa.destroy(l);
    const tree = try parse(gpa, part.language, &copy, holes) orelse {
        gpa.destroy(l);
        copy.deinit();
        gpa.free(holes);
        return null;
    };
    l.* = .{ .language = part.language, .holes = holes, .buf = copy, .tree = tree, .pass = self.pass };
    self.list.appendAssumeCapacity(l);
    return l;
}

fn sameRanges(a: []const Range, b: []const Range) bool {
    if (a.len != b.len) return false;
    for (a, b) |x, y| if (x.min != y.min or x.max != y.max) return false;
    return true;
}

/// The tree of `buf`'s text, as it was made, without `holes`.
fn parse(gpa: Allocator, language: Language, buf: *const Buffer, holes: []const Range) Allocator.Error!?*ts.TSTree {
    const parser = ts.ts_parser_new() orelse return null;
    defer ts.ts_parser_delete(parser);
    if (!ts.ts_parser_set_language(parser, language.grammar())) std.debug.panic("the {t} grammar does not suit tree-sitter", .{language});
    if (holes.len != 0) {
        const ranges = try gpa.alloc(ts.TSRange, holes.len + 1);
        defer gpa.free(ranges);
        var n: usize = 0;
        var at: u64 = 0;
        for (0..holes.len + 1) |i| {
            const end = if (i < holes.len) holes[i].min else buf.len();
            if (end > at) {
                ranges[n] = .{ .start_byte = @intCast(at), .end_byte = @intCast(end), .start_point = point(buf, at), .end_point = point(buf, end) };
                n += 1;
            }
            if (i < holes.len) at = holes[i].max;
        }
        // none at all would be taken as the whole text
        if (n == 0 or !ts.ts_parser_set_included_ranges(parser, ranges.ptr, @intCast(n))) return null;
    }
    const t = buf.original;
    return ts.ts_parser_parse_string(parser, null, t.ptr, @intCast(t.len));
}

fn point(buf: *const Buffer, offset: u64) ts.TSPoint {
    const p = buf.pointOf(offset);
    return .{ .row = @intCast(p.row), .column = @intCast(p.column) };
}
