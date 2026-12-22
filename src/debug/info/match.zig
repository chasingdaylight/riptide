//! A name looked up in the name maps of the loaded RDIs: globals, thread
//! variables, constants, procedures and types, a container's part of the
//! name (`a.b` or `a::b`) checked against each match's own.
//! `di_match_artifact_create` and `di_match_from_string` (`src/dbg_info/
//! dbg_info.c`) of the RAD Debugger at d33d0a49 (MIT; Epic Games Tools),
//! on the caller's thread rather than as an artifact.

const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");
const DebugInfo = @import("DebugInfo.zig");

const artifact = rstd.artifact;
const rdi = rstd.rdi;
const Allocator = std.mem.Allocator;
const Key = types.Key;
const Match = types.Match;
const MatchFlags = types.MatchFlags;

const Kind = struct { map: rdi.format.NameMapKind, section: rdi.SectionKind };

const kinds = [_]Kind{
    .{ .map = .global_variables, .section = .global_variables },
    .{ .map = .thread_variables, .section = .thread_variables },
    .{ .map = .constants, .section = .constants },
    .{ .map = .procedures, .section = .procedures },
    .{ .map = .types, .section = .type_nodes },
};

/// The match of `name`: the `match_index`th from the last of its matches,
/// in `unit_idx` unless that is 0. Where several RDIs have one, the one in
/// `preferred` wins, else the first; the reference's lanes keep whichever
/// they found last.
pub fn matchFromString(di: *DebugInfo, arena: Allocator, access: *artifact.Access, name: []const u8, match_index: u32, unit_idx: u32, flags: MatchFlags, preferred: Key) Allocator.Error!Match {
    const split = splitName(name);
    const fully_qualified = try fullyQualified(arena, split);
    const enabled = [_]bool{ flags.global_vars, flags.thread_vars, flags.constants, flags.procedures, flags.types };
    const keys = try di.allLoadedKeys(arena);
    var found: Match = .{};
    for (kinds, enabled) |kind, on| {
        if (!on) continue;
        for (keys) |key| {
            if (!flags.allow_other_debug_infos and !key.eql(preferred)) continue;
            const p = (try di.rdiFromKey(access, key, false, 0)) orelse continue;
            const m = try matchIn(arena, p, kind, split, fully_qualified, match_index, unit_idx);
            if (m.idx == 0) continue;
            const hit: Match = .{ .key = key, .section_kind = kind.section, .idx = m.idx, .count = m.count };
            if (preferred.isZero() or key.eql(preferred)) return hit;
            if (found.idx == 0) found = hit;
        }
    }
    return found;
}

const Split = struct { container: []const u8, leaf: []const u8 };

/// The container's part and the leaf: split at the last `.` or `::`.
fn splitName(name: []const u8) Split {
    var container_opl: usize = 0;
    var leaf_first: usize = 0;
    var off: usize = 0;
    while (off + 1 < name.len) : (off += 1) {
        if (name[off] == '.') {
            container_opl = off;
            leaf_first = off + 1;
        } else if (name[off] == ':' and name[off + 1] == ':') {
            container_opl = off;
            leaf_first = off + 2;
        }
    }
    return .{ .container = name[0..container_opl], .leaf = name[leaf_first..] };
}

/// The name with its container's `.`s turned to `::`, outside template
/// arguments.
fn fullyQualified(arena: Allocator, s: Split) Allocator.Error![]const u8 {
    if (s.container.len == 0) return s.leaf;
    const c = s.container;
    var parts: std.ArrayList([]const u8) = .empty;
    var off: usize = 0;
    while (off < c.len) {
        var sep_pos = c.len;
        var sep_size: usize = 0;
        var depth: usize = 0;
        var o = off;
        while (o + 1 < c.len) : (o += 1) {
            if (depth == 0 and c[o] == '.') {
                sep_pos = o;
                sep_size = 1;
                break;
            } else if (depth == 0 and c[o] == ':' and c[o + 1] == ':') {
                sep_pos = o;
                sep_size = 2;
                break;
            } else if (c[o] == '<') {
                depth += 1;
            } else if (c[o] == '>') {
                depth -|= 1;
            }
        }
        try parts.append(arena, c[off..sep_pos]);
        off = sep_pos + sep_size;
    }
    try parts.append(arena, s.leaf);
    return std.mem.join(arena, "::", parts.items);
}

const Found = struct { idx: u32 = 0, count: u32 = 0 };

fn matchIn(arena: Allocator, p: *const rdi.Parsed, kind: Kind, s: Split, fully_qualified: []const u8, match_index: u32, unit_idx: u32) Allocator.Error!Found {
    const map = p.nameMap(p.element(.name_maps, @backingInt(kind.map)));
    const matches = p.matchesFromMapNode(p.nameMapLookup(map, s.leaf));
    var filtered: std.ArrayList(u32) = .empty;
    const unit = p.element(.units, unit_idx);
    for (0..@intCast(matches.len)) |i| {
        const m = matches.get(i);
        if (s.container.len != 0 and !try qualifiedNameIs(arena, p, kind.section, m, fully_qualified)) continue;
        if (unit_idx != 0 and !inUnit(unit, kind.section, m)) continue;
        try filtered.append(arena, m);
    }
    const n = filtered.items.len;
    if (n == 0) return .{};
    const selected = (n - 1) - @min(match_index, n - 1);
    return .{ .idx = filtered.items[selected], .count = @intCast(n) };
}

fn qualifiedNameIs(arena: Allocator, p: *const rdi.Parsed, section: rdi.SectionKind, idx: u32, want: []const u8) Allocator.Error!bool {
    const got = switch (section) {
        .global_variables => try rdi.local.fullyQualifiedSymbol(arena, p, p.element(.global_variables, idx)),
        .thread_variables => try rdi.local.fullyQualifiedSymbol(arena, p, p.element(.thread_variables, idx)),
        .constants => try rdi.local.fullyQualifiedSymbol(arena, p, p.element(.constants, idx)),
        .procedures => try rdi.local.fullyQualifiedSymbol(arena, p, p.element(.procedures, idx)),
        .type_nodes => blk: {
            // at the match's index; the reference reads the type at its position in the run
            const t = p.element(.type_nodes, idx);
            if (!t.kind.isUserDefined()) return false;
            break :blk try rdi.local.fullyQualifiedType(arena, p, t);
        },
        else => return false,
    };
    return std.mem.eql(u8, got, want);
}

fn inUnit(unit: rdi.format.Unit, section: rdi.SectionKind, m: u32) bool {
    return switch (section) {
        .global_variables => within(m, unit.global_variables_first_idx, unit.global_variables_count),
        .thread_variables => within(m, unit.thread_variables_first_idx, unit.thread_variables_count),
        .constants => within(m, unit.constants_first_idx, unit.constants_count),
        .procedures => within(m, unit.procedures_first_idx, unit.procedures_count),
        else => true,
    };
}

fn within(m: u32, first: u32, count: u32) bool {
    return first <= m and @as(u64, m) < @as(u64, first) + count;
}
