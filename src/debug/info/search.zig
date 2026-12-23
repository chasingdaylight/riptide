//! Searches over every loaded RDI: the elements of one table whose names
//! hold every space-separated part of a query, fewest bytes missed first.
//! `di_search_artifact_create` and `di_search_item_array_from_target_query`
//! (`src/dbg_info/dbg_info.c`) of the RAD Debugger at d33d0a49 (MIT; Epic
//! Games Tools), on the caller's thread rather than as an artifact, its
//! radix sort a sort by the same keys.
// cspell:ignore Wyhash udts

const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");
const DebugInfo = @import("DebugInfo.zig");

const artifact = rstd.artifact;
const rdi = rstd.rdi;
const fuzzy = rstd.rgl.drawlist.fuzzy;
const Allocator = std.mem.Allocator;
const Key = types.Key;
const SearchItem = types.SearchItem;

/// The tables a search reads.
pub const Target = enum { procedures, global_variables, thread_variables, constants, udts, source_files };

/// The items of `target` matching `query` in every loaded RDI, in `arena`;
/// what it reads stays alive until `access` closes.
pub fn search(di: *DebugInfo, arena: Allocator, access: *artifact.Access, target: Target, query: []const u8) Allocator.Error![]SearchItem {
    const keys = try di.allLoadedKeys(arena);
    var items: std.ArrayList(SearchItem) = .empty;
    for (keys) |key| {
        const p = (try di.rdiFromKey(access, key, false, 0)) orelse continue;
        try searchParsed(di.gpa, arena, p, key, target, query, &items);
    }
    return sorted(arena, items.items);
}

/// The items of `target` in `p` matching `query`, under `key`, onto `items`.
pub fn searchParsed(gpa: Allocator, arena: Allocator, p: *const rdi.Parsed, key: Key, target: Target, query: []const u8, items: *std.ArrayList(SearchItem)) Allocator.Error!void {
    var scratch_state: std.heap.ArenaAllocator = .init(gpa);
    defer scratch_state.deinit();
    switch (target) {
        inline else => |t| try searchTable(t, arena, &scratch_state, p, key, query, items),
    }
}

/// `items` fewest bytes missed first, in `arena`.
pub fn sorted(arena: Allocator, items: []const SearchItem) Allocator.Error![]SearchItem {
    const records = try arena.alloc(Record, items.len);
    for (records, items) |*r, *it| {
        r.* = .{ .sort_key = ((it.missed_size & 0xffff_ffff) << 32) | (std.hash.Wyhash.hash(it.idx, it.key.bytes()) & 0xffff_ffff), .item = it.* };
    }
    std.sort.pdq(Record, records, {}, Record.lessThan);
    const out = try arena.alloc(SearchItem, records.len);
    for (out, records) |*o, r| o.* = r.item;
    return out;
}

const Record = struct {
    sort_key: u64,
    item: SearchItem,

    fn lessThan(_: void, a: Record, b: Record) bool {
        return a.sort_key < b.sort_key;
    }
};

fn searchTable(comptime target: Target, arena: Allocator, scratch_state: *std.heap.ArenaAllocator, p: *const rdi.Parsed, key: Key, query: []const u8, items: *std.ArrayList(SearchItem)) Allocator.Error!void {
    const table = p.table(comptime sectionOf(target));
    var idx: u64 = 0;
    while (idx < table.len) : (idx += 1) {
        _ = scratch_state.reset(.retain_capacity);
        const scratch = scratch_state.allocator();
        const element = table.get(idx);
        const name: []const u8 = switch (target) {
            .udts => try rdi.local.fullyQualifiedUdt(scratch, p, element),
            .source_files => try rdi.local.pathFromPathNodeIdx(scratch, p, element.file_path_node_idx),
            else => try rdi.local.fullyQualifiedSymbol(scratch, p, element),
        };
        if (name.len == 0) continue;
        const matches = try fuzzy.find(scratch, query, name);
        if (!matches.all()) continue;
        try items.append(arena, .{ .idx = idx, .key = key, .missed_size = name.len -| matches.total_dim });
    }
}

fn sectionOf(target: Target) rdi.SectionKind {
    return switch (target) {
        .procedures => .procedures,
        .global_variables => .global_variables,
        .thread_variables => .thread_variables,
        .constants => .constants,
        .udts => .udts,
        .source_files => .source_files,
    };
}
