//! The names that may stand where an expression is typed (#873): a type's
//! members after `.` and `->`, else the frame's locals, the members of its
//! method's object, then the program's globals, functions and types.
//! RIPTIDE's own; the RAD Debugger's lists its collections alone.

const std = @import("std");
const rstd = @import("rstd");
const core = @import("core.zig");
const maps = @import("maps.zig");
const token = @import("token.zig");
const bundles = @import("bundles.zig");
const keys = @import("types/keys.zig");
const members = @import("types/members.zig");
const ops = @import("types/ops.zig");
const string = @import("types/string.zig");
const Ctx = @import("Ctx.zig");

const Allocator = std.mem.Allocator;
const fuzzy = rstd.rgl.drawlist.fuzzy;
const rdi = rstd.rdi;

/// The most names given.
pub const max_items = 200;
/// The shortest name looked for in the whole program.
const min_program_needle = 2;

pub const Kind = enum { local, member, global, function, type };

pub const Item = struct {
    kind: Kind,
    name: []const u8,
    /// What to write for it: the name, in backticks where it is more than
    /// an expression reads as one.
    text: []const u8,
    /// A local's or a member's type.
    type: []const u8 = "",
};

/// A name being typed: `text[start..end]`.
pub const Place = struct {
    start: usize,
    end: usize,
    /// The expression whose member it is, and where it begins; empty for
    /// any other name.
    base: []const u8 = "",
    base_start: usize = 0,
};

/// The names for a place, and where what they replace begins: before the
/// place where what is there is no expression but a name's first part, as
/// Zig's names have dots.
pub const Names = struct { start: usize, items: []const Item = &.{} };

fn isNameByte(b: u8) bool {
    return std.ascii.isAlphanumeric(b) or b == '_' or b == '$' or b == '@';
}

/// The first byte of the name, with its `::`, that ends at `end`.
fn nameStart(text: []const u8, end: usize) usize {
    var i = end;
    while (i > 0) {
        if (isNameByte(text[i - 1])) {
            i -= 1;
        } else if (i >= 2 and text[i - 1] == ':' and text[i - 2] == ':') {
            i -= 2;
        } else break;
    }
    return i;
}

fn trimmed(text: []const u8, end: usize) usize {
    return std.mem.trimEnd(u8, text[0..end], maps.whitespace).len;
}

/// The end of what is before a member access that ends at `end`.
fn beforeAccess(text: []const u8, end: usize) ?usize {
    const e = trimmed(text, end);
    if (std.mem.endsWith(u8, text[0..e], "->")) return e - 2;
    if (std.mem.endsWith(u8, text[0..e], ".")) return e - 1;
    return null;
}

/// The first byte of the operand that ends at `end`: names, calls,
/// subscripts and groups with the member accesses between them.
fn operandStart(text: []const u8, end: usize) ?usize {
    var i = trimmed(text, end);
    while (true) {
        // what follows a name: brackets, from the last
        var grouped = false;
        while (i > 0 and (text[i - 1] == ')' or text[i - 1] == ']')) {
            var depth: usize = 0;
            while (i > 0) {
                i -= 1;
                switch (text[i]) {
                    ')', ']' => depth += 1,
                    '(', '[' => {
                        depth -= 1;
                        if (depth == 0) break;
                    },
                    else => {},
                }
            } else return null;
            grouped = true;
            if (trimmed(text, i) != 0 and std.mem.findScalar(u8, "])`", text[trimmed(text, i) - 1]) != null) i = trimmed(text, i);
        }
        // a blank may stand between a name and its brackets
        const e = trimmed(text, i);
        if (grouped and nameStart(text, e) != e) i = e;
        const start = if (i > 0 and text[i - 1] == '`')
            std.mem.findScalarLast(u8, text[0 .. i - 1], '`') orelse return null
        else
            nameStart(text, i);
        if (start == i and !grouped) return null;
        i = trimmed(text, beforeAccess(text, start) orelse return start);
    }
}

/// Whether `text` ends in a text, a character or a name in backticks that
/// is not closed, which is no token yet.
fn inQuotes(text: []const u8) bool {
    var quote: ?u8 = null;
    var i: usize = 0;
    while (i < text.len) : (i += 1) switch (text[i]) {
        '"', '\'', '`' => |b| quote = if (quote == null) b else if (quote == b) null else quote,
        '\\' => if (quote != null) {
            i += 1;
        },
        else => {},
    };
    return quote != null;
}

/// The name being typed at `cursor`; null in a number or a text, or where
/// a member is asked of nothing.
pub fn placeAt(a: Allocator, text: []const u8, cursor: usize) Allocator.Error!?Place {
    const end = @min(cursor, text.len);
    if (inQuotes(text[0..end])) return null;
    const tokens = try token.fromText(a, text[0..end]);
    if (tokens.len != 0) {
        const last = tokens[tokens.len - 1];
        if (last.range.max >= end) switch (last.kind) {
            .numeric, .string_literal, .char_literal, .comment => return null,
            else => {},
        };
    }
    const start = nameStart(text, end);
    const base_end = beforeAccess(text, start) orelse return .{ .start = start, .end = end };
    const base_start = operandStart(text, base_end) orelse return null;
    return .{ .start = start, .end = end, .base = std.mem.trim(u8, text[base_start..base_end], maps.whitespace), .base_start = base_start };
}

const Found = struct { item: Item, rank: u64 };

/// Names that begin with the needle first, the frame's before the
/// program's; those as they were found, these the shorter first.
const List = struct {
    a: Allocator,
    needle: []const u8,
    found: std.ArrayList(Found) = .empty,
    names: std.StringHashMapUnmanaged(void) = .empty,

    fn add(l: *List, item: Item) Allocator.Error!void {
        if (item.name.len == 0 or !(try fuzzy.find(l.a, l.needle, item.name)).all()) return;
        if ((try l.names.getOrPut(l.a, item.name)).found_existing) return;
        const begins = std.ascii.startsWithIgnoreCase(item.name, l.needle);
        const tier: u64 = switch (item.kind) {
            .local => 0,
            .member => 1,
            .global, .function, .type => 2 + @min(item.name.len, 0xffff),
        };
        const rank = @as(u64, @intFromBool(!begins)) << 60 | tier << 32 | l.found.items.len;
        try l.found.append(l.a, .{ .item = item, .rank = rank });
    }

    fn lessThan(_: void, x: Found, y: Found) bool {
        return x.rank < y.rank;
    }
};

/// The names for `place` in `text`, in `a`, the likeliest first.
pub fn names(c: *Ctx, a: Allocator, text: []const u8, place: Place) core.Error!Names {
    var start = place.start;
    var list: List = .{ .a = a, .needle = text[start..place.end] };
    if (place.base.len != 0) {
        if (!try addMembers(c, a, place.base, &list)) {
            start = place.base_start;
            list.needle = text[start..place.end];
            try addProgram(c, a, &list);
        }
    } else {
        const locals = try a.dupe(maps.NumMap.Node, c.ir.locals_map.nodes());
        maps.NumMap.sortByNum(locals);
        for (locals) |n| try list.add(.{ .kind = .local, .name = n.string, .text = n.string });
        for (c.ir.member_map.nodes()) |n| try list.add(.{ .kind = .member, .name = n.string, .text = n.string });
        try addProgram(c, a, &list);
    }
    std.sort.pdq(Found, list.found.items, {}, List.lessThan);
    const out = try a.alloc(Item, @min(list.found.items.len, max_items));
    for (out, list.found.items[0..out.len]) |*o, f| {
        o.* = f.item;
        o.name = try a.dupe(u8, o.name);
        o.text = try a.dupe(u8, o.text);
        if (o.type.len == 0) if (o.kind == .local or o.kind == .member) {
            o.type = try string.fromKey(c, a, (try bundles.evalFromString(c, o.text)).irtree.type_key);
        };
    }
    return .{ .start = start, .items = out };
}

fn addProgram(c: *Ctx, a: Allocator, list: *List) core.Error!void {
    if (list.needle.len < min_program_needle) return;
    inline for (.{ .global_variables, .thread_variables, .procedures, .udts }) |t| {
        for (c.base.dbg_infos) |d| try addTable(t, c, a, d.rdi, list);
    }
}

/// The data members of the type of `base`, or of what it points at; false
/// where it is no expression.
fn addMembers(c: *Ctx, a: Allocator, base: []const u8, list: *List) core.Error!bool {
    const e = try bundles.evalFromString(c, base);
    if (e.irtree.mode == .null) return false;
    var key = try ops.unwrap(c, e.irtree.type_key, ops.Unwrap.all_decorative);
    // `.` reaches through one pointer, as `->` does
    key = try ops.unwrap(c, try pointee(c, key), ops.Unwrap.all_decorative);
    for (try members.dataMembersFromKey(c, a, key)) |m| {
        if (m.kind != .data_field) continue;
        try list.add(.{ .kind = .member, .name = m.name, .text = m.name, .type = try string.fromKey(c, a, m.type_key) });
    }
    return true;
}

fn pointee(c: *Ctx, key: core.TypeKey) core.Error!core.TypeKey {
    return switch (keys.kindFromKey(key)) {
        .ptr, .lref, .rref => try ops.direct(c, key),
        else => key,
    };
}

fn addTable(comptime table: rdi.SectionKind, c: *Ctx, a: Allocator, p: *const rdi.Parsed, list: *List) Allocator.Error!void {
    const kind: Kind = switch (table) {
        .global_variables, .thread_variables => .global,
        .procedures => .function,
        .udts => .type,
        else => comptime unreachable,
    };
    var scratch: std.heap.ArenaAllocator = .init(c.gpa);
    defer scratch.deinit();
    const elements = p.table(table);
    for (0..@intCast(elements.len)) |i| {
        _ = scratch.reset(.retain_capacity);
        const s = scratch.allocator();
        const name = if (table == .udts) try rdi.local.fullyQualifiedUdt(s, p, elements.get(i)) else try rdi.local.fullyQualifiedSymbol(s, p, elements.get(i));
        if (name.len == 0 or !(try fuzzy.find(s, list.needle, name)).all()) continue;
        const kept = try a.dupe(u8, name);
        try list.add(.{ .kind = kind, .name = kept, .text = try quoted(a, kept) });
    }
}

/// `name` as an expression has it: in backticks where it is more than
/// identifiers and dots.
pub fn quoted(a: Allocator, name: []const u8) Allocator.Error![]const u8 {
    for (try token.fromText(a, name)) |t| {
        const s = name[@intCast(t.range.min)..@intCast(t.range.max)];
        if (t.kind != .identifier and !std.mem.eql(u8, s, ".")) return a.print("`{s}`", .{name});
    }
    return name;
}

test {
    _ = @import("_test/complete.zig");
}
