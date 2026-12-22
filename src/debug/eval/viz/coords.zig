//! A block tree's rows as one list: the ranges of each block between its
//! children, and the numbers of rows (semantic, from 1; a single-item
//! block counts once) and of visual rows (vnums). Ported from the RAD
//! Debugger's `eval_visualization/eval_visualization_core.c` ("Block
//! Coordinate Spaces") at d33d0a49 (MIT; Epic Games Tools).
// cspell:ignore vnum vnums vidx

const std = @import("std");
const core = @import("../core.zig");
const viz = @import("core.zig");

const Allocator = std.mem.Allocator;
const Block = viz.Block;
const BlockRange = viz.BlockRange;
const BlockRangeList = viz.BlockRangeList;
const Key = viz.Key;
const Range = core.Range;

/// What is left of one block to list: its rows in `range`, up to
/// `next_child`.
const Task = struct {
    next: ?*Task = null,
    block: *Block,
    next_child: *Block,
    range: Range,
};

/// `ev_block_range_list_from_tree`: depth first, each block's rows up to
/// and including the row its next child follows, then the child's, then
/// the rest.
pub fn rangeListFromTree(a: Allocator, scratch: Allocator, tree: *const viz.BlockTree) Allocator.Error!BlockRangeList {
    var list: std.ArrayList(BlockRange) = .empty;
    var start: Task = .{ .block = tree.root, .next_child = tree.root.first, .range = .{ .max = tree.root.row_count } };
    var task: ?*Task = &start;
    while (task) |t| : (task = t.next) {
        var range = t.range;
        if (!t.next_child.isNil()) range.max = t.next_child.split_relative_idx + 1;
        if (range.len() != 0) try list.append(a, .{ .block = t.block, .range = range });

        if (!t.next_child.isNil()) {
            const child = try scratch.create(Task);
            child.* = .{ .next = t.next, .block = t.next_child, .next_child = t.next_child.first, .range = .{ .max = t.next_child.row_count } };
            t.next = child;
            const rest: Range = .{ .min = t.next_child.split_relative_idx + 1, .max = t.range.max };
            if (rest.max >= rest.min) {
                const remainder = try scratch.create(Task);
                remainder.* = .{ .next = child.next, .block = t.block, .next_child = t.next_child.next, .range = rest };
                child.next = remainder;
            }
        }
    }
    return .{ .items = try list.toOwnedSlice(a) };
}

/// The rows a range counts as: one for a single item.
fn semanticSize(r: BlockRange) u64 {
    return if (r.block.viz_expand_info.single_item) 1 else r.range.len();
}

/// `ev_block_range_from_num`.
pub fn blockRangeFromNum(list: *const BlockRangeList, num: u64) BlockRange {
    var base_num: u64 = 1;
    for (list.items) |r| {
        const size = semanticSize(r);
        if (base_num <= num and num < base_num + size) return r;
        base_num += size;
    }
    return .{};
}

/// `ev_key_from_num`: the key of row `num`; the root row's where none is.
pub fn keyFromNum(list: *const BlockRangeList, num: u64) Key {
    var key: Key = .zero;
    if (list.items.len != 0) key = Key.make(Key.root().hash(), 1);
    var base_num: u64 = 1;
    for (list.items) |r| {
        const size = semanticSize(r);
        if (base_num <= num and num < base_num + size) {
            const relative_num = (num - base_num) + r.range.min + 1;
            return Key.make(r.block.key.hash(), r.block.idFromNum(relative_num));
        }
        base_num += size;
    }
    return key;
}

/// `ev_num_from_key`: 0 where the key is not listed.
pub fn numFromKey(list: *const BlockRangeList, key: Key) u64 {
    var base_num: u64 = 1;
    for (list.items) |r| {
        if (r.block.key.hash() == key.parent_hash) {
            const relative_num = r.block.numFromId(key.child_id);
            const num_range: Range = .{ .min = r.range.min, .max = if (r.block.viz_expand_info.single_item) r.range.min + 1 else r.range.max };
            const rel = relative_num -% 1;
            if (num_range.min <= rel and rel < num_range.max) return base_num + (rel - r.range.min);
        }
        base_num += semanticSize(r);
    }
    return 0;
}

/// `ev_vnum_from_num`: the first visual row of row `num`; the one past
/// the end where there is none.
pub fn vnumFromNum(list: *const BlockRangeList, num: u64) u64 {
    var base_vnum: u64 = 1;
    var base_num: u64 = 1;
    for (list.items) |r| {
        const next_base_num = base_num + semanticSize(r);
        if (base_num <= num and num < next_base_num) {
            const relative_vnum = if (r.block.viz_expand_info.single_item) 0 else num - base_num;
            return base_vnum + relative_vnum;
        }
        base_num = next_base_num;
        base_vnum += r.range.len();
    }
    return base_vnum;
}

/// `ev_num_from_vnum`: 0 where there is none.
pub fn numFromVnum(list: *const BlockRangeList, vnum: u64) u64 {
    var base_vnum: u64 = 1;
    var base_num: u64 = 1;
    for (list.items) |r| {
        const next_base_vnum = base_vnum + r.range.len();
        if (base_vnum <= vnum and vnum < next_base_vnum) {
            const relative_num = if (r.block.viz_expand_info.single_item) 0 else vnum - base_vnum;
            return base_num + relative_num;
        }
        base_vnum = next_base_vnum;
        base_num += semanticSize(r);
    }
    return 0;
}
