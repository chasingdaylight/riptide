//! A name looked up across the context's debug information: global and
//! thread variables, constants, procedures and types, by their leaf name
//! and filtered by their containers and unit. The evaluator's use of the
//! RAD Debugger's `di_match_from_string` and its `di_match_artifact_create`
//! (`dbg_info/dbg_info.c` at d33d0a49; MIT; Epic Games Tools), over the
//! debug information the context holds rather than the debug-info cache,
//! on one lane. An engine with its own cache sets `Ctx.Base.match`.

const std = @import("std");
const rstd = @import("rstd");
const core = @import("core.zig");
const Ctx = @import("Ctx.zig");

const rdi = rstd.rdi;
const SectionKind = rdi.SectionKind;

/// `DI_MatchFlags`.
pub const Flags = u32;
pub const Flag = struct {
    pub const allow_other_debug_infos: Flags = 1 << 0;
    pub const global_vars: Flags = 1 << 1;
    pub const thread_vars: Flags = 1 << 2;
    pub const procedures: Flags = 1 << 3;
    pub const constants: Flags = 1 << 4;
    pub const types: Flags = 1 << 5;
    pub const all_symbols: Flags = global_vars | thread_vars | procedures | constants | types;
};

/// `DI_Match`: which debug information (its number in the context, from
/// 1; 0 for none), which table and which element.
pub const Match = struct {
    dbg_info_num: u32 = 0,
    section_kind: SectionKind = .null,
    idx: u32 = 0,
    count: u32 = 0,
};

/// The hook `Ctx.Base.match` takes.
pub const MatchFn = *const fn (user: ?*anyopaque, name: []const u8, match_index: u32, unit_idx: u32, flags: Flags, target: *const core.DbgInfo) Match;

const kinds = [_]struct { map: rdi.format.NameMapKind, section: SectionKind, flag: Flags }{
    .{ .map = .global_variables, .section = .global_variables, .flag = Flag.global_vars },
    .{ .map = .thread_variables, .section = .thread_variables, .flag = Flag.thread_vars },
    .{ .map = .constants, .section = .constants, .flag = Flag.constants },
    .{ .map = .procedures, .section = .procedures, .flag = Flag.procedures },
    .{ .map = .types, .section = .type_nodes, .flag = Flag.types },
};

/// Where the leaf of a qualified name starts, past the last `.` or `::`
/// outside a template's arguments; the reference looks within them too.
fn leafStart(name: []const u8) usize {
    var start: usize = 0;
    var depth: usize = 0;
    for (name, 0..) |ch, i| switch (ch) {
        '<' => depth += 1,
        '>' => depth -|= 1,
        '.' => if (depth == 0) {
            start = i + 1;
        },
        ':' => if (depth == 0 and i != 0 and name[i - 1] == ':') {
            start = i + 1;
        },
        else => {},
    };
    return start;
}

test "eval: the leaf of a qualified name" {
    try std.testing.expectEqual(5, leafStart("std::vector<std::string>"));
    try std.testing.expectEqual(26, leafStart("std::vector<std::string>::iterator"));
    try std.testing.expectEqual(2, leafStart("a.b"));
    try std.testing.expectEqual(0, leafStart("main"));
}

/// `di_match_from_string`: the `match_index`th match from the last of
/// `name`. As the reference's one lane does, a later table or debug
/// information's match replaces an earlier one's.
/// Without `allow_other_debug_infos`, only `target` is searched.
pub fn fromString(c: *Ctx, name: []const u8, match_index: u32, unit_idx: u32, flags: Flags, target: *const core.DbgInfo) Match {
    var scratch_state: std.heap.ArenaAllocator = .init(c.gpa);
    defer scratch_state.deinit();
    const scratch = scratch_state.allocator();
    return fromStringIn(scratch, c, name, match_index, unit_idx, flags, target) catch .{};
}

fn fromStringIn(scratch: std.mem.Allocator, c: *Ctx, name: []const u8, match_index: u32, unit_idx: u32, flags: Flags, target: *const core.DbgInfo) !Match {
    const leaf = name[leafStart(name)..];
    const container = std.mem.trimEnd(u8, name[0 .. name.len - leaf.len], ".:");
    const qualified = if (container.len != 0) try qualifiedName(scratch, container, leaf) else name;

    var result: Match = .{};
    for (kinds) |k| {
        if (flags & k.flag == 0) continue;
        for (c.base.dbg_infos, 0..) |*dbg, dbg_idx| {
            if (flags & Flag.allow_other_debug_infos == 0 and dbg != target) continue;
            const p = dbg.rdi;
            const unit = p.element(.units, unit_idx);
            const map = p.nameMap(p.element(.name_maps, @backingInt(k.map)));
            const matches = p.matchesFromMapNode(p.nameMapLookup(map, leaf));
            var filtered: std.ArrayList(u32) = .empty;
            for (0..@intCast(matches.len)) |i| {
                const m = matches.get(i);
                if (container.len != 0) {
                    const full = switch (k.section) {
                        .type_nodes => blk: {
                            // the reference reads the type at the match's place in the list (a slip); this reads the match
                            const t = p.element(.type_nodes, m);
                            if (!t.kind.isUserDefined()) continue;
                            break :blk try rdi.local.fullyQualifiedType(scratch, p, t);
                        },
                        .global_variables => try rdi.local.fullyQualifiedSymbol(scratch, p, p.element(.global_variables, m)),
                        .thread_variables => try rdi.local.fullyQualifiedSymbol(scratch, p, p.element(.thread_variables, m)),
                        .constants => try rdi.local.fullyQualifiedSymbol(scratch, p, p.element(.constants, m)),
                        else => try rdi.local.fullyQualifiedSymbol(scratch, p, p.element(.procedures, m)),
                    };
                    if (!std.mem.eql(u8, full, qualified)) continue;
                }
                if (unit_idx != 0) {
                    const hits = switch (k.section) {
                        .global_variables => within(m, unit.global_variables_first_idx, unit.global_variables_count),
                        .thread_variables => within(m, unit.thread_variables_first_idx, unit.thread_variables_count),
                        .constants => within(m, unit.constants_first_idx, unit.constants_count),
                        .procedures => within(m, unit.procedures_first_idx, unit.procedures_count),
                        else => true,
                    };
                    if (!hits) continue;
                }
                try filtered.append(scratch, m);
            }
            if (filtered.items.len != 0) {
                const n: u32 = @intCast(filtered.items.len);
                const selected = (n - 1) - @min(match_index, n - 1);
                result = .{ .dbg_info_num = @intCast(dbg_idx + 1), .section_kind = k.section, .idx = filtered.items[selected], .count = n };
            }
        }
    }
    return if (result.idx != 0) result else .{};
}

fn within(m: u32, first: u32, count: u32) bool {
    return first <= m and m < first + count;
}

/// The container's parts, split at `.` and `::` outside template
/// arguments, joined with the leaf by `::`.
fn qualifiedName(a: std.mem.Allocator, container: []const u8, leaf: []const u8) ![]const u8 {
    var parts: std.ArrayList([]const u8) = .empty;
    var off: usize = 0;
    while (off < container.len) {
        var sep_pos = container.len;
        var sep_size: usize = 0;
        var depth: i64 = 0;
        var off2 = off;
        while (off2 + 1 < container.len) : (off2 += 1) {
            if (depth == 0 and container[off2] == '.') {
                sep_pos = off2;
                sep_size = 1;
                break;
            } else if (depth == 0 and container[off2] == ':' and container[off2 + 1] == ':') {
                sep_pos = off2;
                sep_size = 2;
                break;
            } else if (container[off2] == '<') {
                depth += 1;
            } else if (container[off2] == '>') {
                depth = @max(0, depth - 1);
            }
        }
        try parts.append(a, container[off..sep_pos]);
        off = sep_pos + sep_size;
    }
    try parts.append(a, leaf);
    return std.mem.join(a, "::", parts.items);
}
