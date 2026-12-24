//! A tree-sitter query compiled for a language, with the text predicates
//! of its patterns, which tree-sitter leaves to its caller: `#eq?`,
//! `#any-of?`, `#match?` and `#lua-match?`, and their `not-` forms. Of the
//! directives, `#set! injection.language` is read; other predicates and
//! directives are passed over.

const std = @import("std");
const ts = @import("tree_sitter");
const text = @import("rstd").text;

const Allocator = std.mem.Allocator;
const Buffer = text.Buffer;
const Query = @This();

pub const InitError = Allocator.Error || error{BadQuery};

const Op = enum { eq, any_of, match };

/// A capture's text must, or with `negate` must not, equal one of
/// `strings` (or the text of `other`), or match the pattern `strings[0]`.
const Predicate = struct {
    capture: u32,
    op: Op,
    negate: bool,
    strings: []const []const u8,
    other: ?u32,
};

query: *ts.TSQuery,
/// By pattern; their strings are the query's.
predicates: []const []const Predicate,
/// By pattern: the language its `#set! injection.language` gives.
injected: []const ?[]const u8,
arena: std.heap.ArenaAllocator,

pub fn init(gpa: Allocator, language: ?*const ts.TSLanguage, source: []const u8) InitError!Query {
    var err_offset: u32 = 0;
    var err_type: ts.TSQueryError = 0;
    const q = ts.ts_query_new(language, source.ptr, @intCast(source.len), &err_offset, &err_type) orelse return error.BadQuery;
    errdefer ts.ts_query_delete(q);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    const a = arena.allocator();
    const all = try a.alloc([]const Predicate, ts.ts_query_pattern_count(q));
    const injected = try a.alloc(?[]const u8, all.len);
    for (all, injected, 0..) |*p, *in, i| {
        in.* = null;
        var len: u32 = 0;
        const steps_ptr = ts.ts_query_predicates_for_pattern(q, @intCast(i), &len);
        var list: std.ArrayList(Predicate) = .empty;
        if (len != 0) {
            const steps = steps_ptr[0..len];
            var at: usize = 0;
            while (at < steps.len) {
                var end = at;
                while (end < steps.len and steps[end].type != ts.TSQueryPredicateStepTypeDone) end += 1;
                if (try parse(a, q, steps[at..end])) |pred| try list.append(a, pred);
                if (injectionOf(q, steps[at..end])) |name| in.* = name;
                at = end + 1;
            }
        }
        p.* = list.items;
    }
    return .{ .query = q, .predicates = all, .injected = injected, .arena = arena };
}

pub fn deinit(self: *Query) void {
    ts.ts_query_delete(self.query);
    self.arena.deinit();
}

fn string(q: *const ts.TSQuery, id: u32) []const u8 {
    var len: u32 = 0;
    const p = ts.ts_query_string_value_for_id(q, id, &len);
    return if (len == 0) "" else p[0..len];
}

/// The language `steps` set for a pattern's injection, if they do.
fn injectionOf(q: *const ts.TSQuery, steps: []const ts.TSQueryPredicateStep) ?[]const u8 {
    if (steps.len != 3) return null;
    for (steps) |s| if (s.type != ts.TSQueryPredicateStepTypeString) return null;
    if (!std.mem.eql(u8, string(q, steps[0].value_id), "set!") or !std.mem.eql(u8, string(q, steps[1].value_id), "injection.language")) return null;
    return string(q, steps[2].value_id);
}

/// The predicate of `steps`, one predicate's steps; null for one not had.
fn parse(a: Allocator, q: *const ts.TSQuery, steps: []const ts.TSQueryPredicateStep) Allocator.Error!?Predicate {
    if (steps.len < 2 or steps[0].type != ts.TSQueryPredicateStepTypeString) return null;
    if (steps[1].type != ts.TSQueryPredicateStepTypeCapture) return null;
    var name = string(q, steps[0].value_id);
    const negate = std.mem.startsWith(u8, name, "not-");
    if (negate) name = name[4..];
    const op: Op = if (std.mem.eql(u8, name, "eq?"))
        .eq
    else if (std.mem.eql(u8, name, "any-of?"))
        .any_of
    else if (std.mem.eql(u8, name, "match?") or std.mem.eql(u8, name, "lua-match?"))
        .match
    else
        return null;
    var strings: std.ArrayList([]const u8) = .empty;
    var other: ?u32 = null;
    for (steps[2..]) |s| {
        if (s.type == ts.TSQueryPredicateStepTypeCapture) other = s.value_id else try strings.append(a, string(q, s.value_id));
    }
    return .{ .capture = steps[1].value_id, .op = op, .negate = negate, .strings = strings.items, .other = other };
}

/// The text of the first node of `m` captured as `capture`, in `arena`;
/// null when there is none.
fn captureText(arena: Allocator, buf: *const Buffer, m: *const ts.TSQueryMatch, capture: u32) Allocator.Error!?[]const u8 {
    for (m.captures[0..m.capture_count]) |c| if (c.index == capture) {
        return try buf.slice(arena, .{ .min = ts.ts_node_start_byte(c.node), .max = ts.ts_node_end_byte(c.node) });
    };
    return null;
}

/// Whether the text of `buf` meets the predicates of `m`'s pattern.
pub fn accepts(self: *const Query, arena: Allocator, buf: *const Buffer, m: *const ts.TSQueryMatch) Allocator.Error!bool {
    for (self.predicates[m.pattern_index]) |p| {
        const t = try captureText(arena, buf, m, p.capture) orelse continue;
        const yes = switch (p.op) {
            .eq => if (p.other) |o| std.mem.eql(u8, t, try captureText(arena, buf, m, o) orelse "") else p.strings.len != 0 and std.mem.eql(u8, t, p.strings[0]),
            .any_of => for (p.strings) |s| {
                if (std.mem.eql(u8, t, s)) break true;
            } else false,
            // a pattern this matcher cannot read matches nothing
            .match => p.strings.len != 0 and (text.pattern.matches(p.strings[0], t) catch false),
        };
        if (yes == p.negate) return false;
    }
    return true;
}

/// The name of capture `id`.
pub fn captureName(self: *const Query, id: u32) []const u8 {
    var len: u32 = 0;
    const p = ts.ts_query_capture_name_for_id(self.query, id, &len);
    return if (len == 0) "" else p[0..len];
}

pub fn captureCount(self: *const Query) u32 {
    return ts.ts_query_capture_count(self.query);
}
